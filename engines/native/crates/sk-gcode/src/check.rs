// SPDX-License-Identifier: AGPL-3.0-only
//! Sanity checks on any slicer's G-code: the G-code guard's first rules (docs/checks.md).

use serde::Serialize;

use crate::parse::{Event, Heater, Parser};

/// The machine the file is meant for.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Limits {
    pub bed_width: f64,
    pub bed_depth: f64,
    pub max_print_height: f64,
    pub nozzle_diameter: f64,
    pub filament_diameter: f64,
    /// mm/s.
    pub max_speed_xy: f64,
    /// mm/s.
    pub max_speed_z: f64,
    pub max_nozzle_temperature: f64,
    pub max_bed_temperature: f64,
    pub min_extrude_temperature: f64,
}

/// A rule from docs/checks.md.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Rule {
    WellFormed,
    HomesFirst,
    InsideBed,
    HeatsBeforeExtruding,
    TemperaturesInRange,
    ExtrusionInRange,
    SpeedsInRange,
    NoMoveBelowLayer,
    CompleteEnd,
}

/// Whether a violation should block sending the file.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    /// The print would fail or be unsafe.
    Error,
    /// Worth knowing, but the firmware copes (for example, it clamps a speed to its limit).
    Warning,
}

/// One failed rule at one line.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Violation {
    pub rule: Rule,
    pub severity: Severity,
    /// 1-based.
    pub line: usize,
    pub message: String,
}

/// Everything [`check`] found.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Report {
    pub violations: Vec<Violation>,
}

impl Report {
    /// No errors (warnings allowed): what the guard needs to let a file through.
    pub fn passed(&self) -> bool {
        self.violations.iter().all(|v| v.severity != Severity::Error)
    }

    /// No violations at all, warnings included: what our own engine's output must be.
    pub fn clean(&self) -> bool {
        self.violations.is_empty()
    }
}

const TOLERANCE: f64 = 0.01;
const MAX_PER_RULE: usize = 100;

struct Checker {
    limits: Limits,
    filament_area: f64,
    violations: Vec<Violation>,
    counts: [usize; 9],
    homed: bool,
    nozzle_ready: bool,
    bed_target: f64,
    bed_ready: bool,
    heat_checked: bool,
    printing: bool,
    highest_z: Option<f64>,
    extruded: bool,
    nozzle_off: bool,
    bed_off: bool,
}

impl Checker {
    fn report(&mut self, rule: Rule, line: usize, message: String) {
        self.report_with(rule, Severity::Error, line, message);
    }

    fn warn(&mut self, rule: Rule, line: usize, message: String) {
        self.report_with(rule, Severity::Warning, line, message);
    }

    fn report_with(&mut self, rule: Rule, severity: Severity, line: usize, message: String) {
        let count = &mut self.counts[rule as usize];
        if *count < MAX_PER_RULE {
            *count += 1;
            self.violations.push(Violation { rule, severity, line, message });
        }
    }

    fn event(&mut self, event: Event<'_>, line: usize) {
        match event {
            Event::Malformed { message } => self.report(Rule::WellFormed, line, message),
            Event::Home => self.homed = true,
            Event::LayerChange => self.printing = true,
            Event::Temperature { heater, target, wait } => self.temperature(heater, target, wait, line),
            Event::Move { from, to, de, feed } => self.motion(from, to, de, feed, line),
            _ => {}
        }
    }

    fn temperature(&mut self, heater: Heater, target: f64, wait: bool, line: usize) {
        let max = match heater {
            Heater::Nozzle => self.limits.max_nozzle_temperature,
            Heater::Bed => self.limits.max_bed_temperature,
        };
        if !(0.0..=max).contains(&target) {
            self.report(Rule::TemperaturesInRange, line, format!("{heater:?} target {target} °C outside 0–{max} °C"));
        }
        match heater {
            Heater::Nozzle => {
                if wait {
                    self.nozzle_ready = target >= self.limits.min_extrude_temperature;
                }
                self.nozzle_off = target == 0.0;
            }
            Heater::Bed => {
                self.bed_target = target;
                if wait {
                    self.bed_ready = true;
                } else if target > 0.0 {
                    self.bed_ready = false;
                }
                self.bed_off = target == 0.0;
            }
        }
    }

    fn motion(&mut self, from: [f64; 3], to: [f64; 3], de: f64, feed: f64, line: usize) {
        let d = [to[0] - from[0], to[1] - from[1], to[2] - from[2]];
        let xy = d[0].hypot(d[1]);
        let length = (xy * xy + d[2] * d[2]).sqrt();
        let moves = length > 1e-9;
        if moves && !self.homed {
            self.report(Rule::HomesFirst, line, "a move before homing (G28)".into());
        }
        let (w, dpt, h) = (self.limits.bed_width, self.limits.bed_depth, self.limits.max_print_height);
        if moves
            && (to[0] < -TOLERANCE
                || to[0] > w + TOLERANCE
                || to[1] < -TOLERANCE
                || to[1] > dpt + TOLERANCE
                || to[2] < -TOLERANCE
                || to[2] > h + TOLERANCE)
        {
            self.report(Rule::InsideBed, line, format!("move to ({:.3}, {:.3}, {:.3}) outside {w}×{dpt}×{h} mm", to[0], to[1], to[2]));
        }
        let extruding = de > 0.0;
        if extruding && !self.heat_checked {
            self.heat_checked = true;
            if !self.nozzle_ready {
                self.report(
                    Rule::HeatsBeforeExtruding,
                    line,
                    format!("extrudes before waiting for the nozzle to reach {} °C", self.limits.min_extrude_temperature),
                );
            }
            if self.bed_target > 0.0 && !self.bed_ready {
                self.report(Rule::HeatsBeforeExtruding, line, "extrudes before waiting for the bed (M190)".into());
            }
        }
        if moves {
            let speed = feed / 60.0;
            if extruding && feed <= 0.0 {
                self.report(Rule::SpeedsInRange, line, "extrudes with a feed rate of 0".into());
            }
            let xy_speed = speed * xy / length;
            let z_speed = speed * d[2].abs() / length;
            if xy_speed > self.limits.max_speed_xy + 1e-6 {
                self.warn(
                    Rule::SpeedsInRange,
                    line,
                    format!("XY speed {xy_speed:.1} mm/s above {} mm/s (the firmware clamps it)", self.limits.max_speed_xy),
                );
            }
            if z_speed > self.limits.max_speed_z + 1e-6 {
                self.warn(
                    Rule::SpeedsInRange,
                    line,
                    format!("Z speed {z_speed:.1} mm/s above {} mm/s (the firmware clamps it)", self.limits.max_speed_z),
                );
            }
        }
        if extruding && xy > 1e-9 {
            let area = de * self.filament_area / length;
            let max = 4.0 * self.limits.nozzle_diameter * self.limits.nozzle_diameter;
            if area > max {
                self.report(Rule::ExtrusionInRange, line, format!("cross-section {area:.3} mm² above {max:.3} mm²"));
            } else if length > 1.0 && area < 0.01 {
                self.warn(Rule::ExtrusionInRange, line, format!("cross-section {area:.4} mm² below 0.01 mm² (under-extruded)"));
            }
        }
        if extruding && moves {
            if self.printing {
                if let Some(z) = self.highest_z {
                    if to[2] < z - TOLERANCE {
                        self.report(Rule::NoMoveBelowLayer, line, format!("extrudes at z {:.3} below {:.3}", to[2], z));
                    }
                }
                self.highest_z = Some(self.highest_z.map_or(to[2], |z| z.max(to[2])));
            }
            self.extruded = true;
            self.nozzle_off = false;
            self.bed_off = false;
        }
    }
}

/// Checks a whole file against `limits`.
pub fn check(text: &str, limits: &Limits) -> Report {
    let mut checker = Checker {
        limits: *limits,
        filament_area: std::f64::consts::PI * (limits.filament_diameter / 2.0).powi(2),
        violations: Vec::new(),
        counts: [0; 9],
        homed: false,
        nozzle_ready: false,
        bed_target: 0.0,
        bed_ready: false,
        heat_checked: false,
        printing: false,
        highest_z: None,
        extruded: false,
        nozzle_off: false,
        bed_off: false,
    };
    let mut parser = Parser::new();
    let mut events = Vec::new();
    for line in text.lines() {
        events.clear();
        parser.line(line, |e| events.push(e));
        for event in events.drain(..) {
            checker.event(event, parser.line);
        }
    }
    if checker.extruded && !(checker.nozzle_off && checker.bed_off) {
        let line = parser.line;
        checker.report(Rule::CompleteEnd, line, "heaters aren't both off after the last extrusion".into());
    }
    let mut report = Report { violations: checker.violations };
    report.violations.sort_by_key(|v| (v.line, v.rule));
    report
}
