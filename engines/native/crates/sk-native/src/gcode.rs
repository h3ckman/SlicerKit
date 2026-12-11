// SPDX-License-Identifier: AGPL-3.0-only
//! The G-code writer for Klipper and Marlin (docs/gcode.md). Every move it writes also goes into
//! the time model, with the same rounded numbers, so the estimate is the file's.

use std::fmt::Write as _;
use std::io::{self, Write};

use sk_gcode::motion::{Estimator, MotionLimits};
use sk_gcode::parse::{Event, Parser};

use crate::geom::Contour;
use crate::plan::{Feature, Path};
use crate::settings::{Flavor, Settings};

/// Longest piece of a path whose flow ramps (the first spiral loop), mm.
const RAMP_STEP: f64 = 0.5;
/// The smallest extrusion written, mm of filament (the E resolution).
const MIN_E: f64 = 0.00001;

/// A number with at most `decimals` decimals, trailing zeros trimmed, `-0` as `0`.
pub fn number(value: f64, decimals: usize) -> String {
    let mut s = format!("{value:.decimals$}");
    if s.contains('.') {
        while s.ends_with('0') {
            s.pop();
        }
        if s.ends_with('.') {
            s.pop();
        }
    }
    if s == "-0" {
        s = "0".into();
    }
    s
}

fn round(value: f64, decimals: i32) -> f64 {
    let scale = 10f64.powi(decimals);
    let r = (value * scale).round() / scale;
    if r == 0.0 { 0.0 } else { r }
}

/// Seconds as `1h 2m 3s`.
pub fn duration(seconds: f64) -> String {
    let total = seconds.max(0.0).round() as u64;
    let (h, m, s) = (total / 3600, total / 60 % 60, total % 60);
    let mut out = String::new();
    if h > 0 {
        let _ = write!(out, "{h}h ");
    }
    if h > 0 || m > 0 {
        let _ = write!(out, "{m}m ");
    }
    let _ = write!(out, "{s}s");
    out
}

/// Cross-section of a line, mm² (docs/walls.md › Extrusion amount).
pub fn cross_section(width: f64, height: f64) -> f64 {
    (width - height).max(0.0) * height + std::f64::consts::PI * (height / 2.0).powi(2)
}

/// An object as the G-code header describes it.
#[derive(Debug, Clone)]
pub struct ObjectLabel {
    pub name: String,
    pub hull: Contour,
}

/// Totals once the file is written.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Totals {
    pub duration_s: f64,
    pub filament_mm: f64,
    pub filament_g: f64,
}

/// Replaces `{key}` with each setting's value; an unknown key is an error.
pub fn fill_template(template: &str, settings: &Settings) -> Result<String, String> {
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        out.push_str(&rest[..open]);
        let after = &rest[open + 1..];
        let Some(close) = after.find('}') else {
            out.push_str(&rest[open..]);
            return Ok(out);
        };
        let key = &after[..close];
        match settings.values.get(key) {
            Some(value) => out.push_str(value),
            None => return Err(format!("the template uses an unknown setting '{{{key}}}'")),
        }
        rest = &after[close + 1..];
    }
    out.push_str(rest);
    Ok(out)
}

/// Writes one file. Positions are absolute (`G90`), extrusion relative (`M83`).
pub struct Writer<'a, W: Write> {
    out: W,
    s: &'a Settings,
    line: String,
    pos: [f64; 3],
    feed: f64,
    retracted: bool,
    feature: Option<Feature>,
    width: Option<f64>,
    estimator: Estimator,
    filament_mm: f64,
    filament_area: f64,
    labels: Vec<String>,
}

impl<'a, W: Write> Writer<'a, W> {
    pub fn new(out: W, settings: &'a Settings) -> Self {
        let limits = MotionLimits {
            max_speed_xy: settings.max_speed_xy,
            max_speed_z: settings.max_speed_z,
            acceleration: settings.max_acceleration,
            square_corner_velocity: settings.square_corner_velocity,
        };
        Writer {
            out,
            s: settings,
            line: String::with_capacity(64),
            pos: [0.0; 3],
            feed: 0.0,
            retracted: false,
            feature: None,
            width: None,
            estimator: Estimator::new(limits),
            filament_mm: 0.0,
            filament_area: std::f64::consts::PI * (settings.filament_diameter / 2.0).powi(2),
            labels: Vec::new(),
        }
    }

    fn emit(&mut self, text: &str) -> io::Result<()> {
        self.out.write_all(text.as_bytes())?;
        self.out.write_all(b"\n")
    }

    /// Runs G-code text (a template or a built-in block) through the time model as well.
    fn block(&mut self, text: &str) -> io::Result<()> {
        let mut parser = Parser { position: self.pos, feed: self.feed, absolute_e: false, ..Parser::new() };
        for line in text.lines() {
            self.emit(line)?;
            let estimator = &mut self.estimator;
            let filament = &mut self.filament_mm;
            parser.line(line, |event| match event {
                Event::Move { from, to, de, feed } => {
                    let d = [to[0] - from[0], to[1] - from[1], to[2] - from[2]];
                    estimator.push(d, de, feed);
                    if de > 0.0 && d.iter().any(|c| c.abs() > 1e-12) {
                        *filament += de;
                    }
                }
                Event::Dwell(seconds) => estimator.dwell(seconds),
                _ => {}
            });
        }
        self.pos = parser.position;
        self.feed = parser.feed;
        Ok(())
    }

    /// Feed in mm/min for `speed` mm/s, whole and never above the limit.
    fn feed_for(speed: f64, limit: f64) -> f64 {
        (speed.min(limit) * 60.0).floor().max(1.0)
    }

    /// Writes one `G0`/`G1` and accounts for it.
    fn motion(&mut self, rapid: bool, to: [f64; 3], de: f64, feed: f64) -> io::Result<()> {
        let to = [round(to[0], 3), round(to[1], 3), round(to[2], 3)];
        let de = round(de, 5);
        let mut line = std::mem::take(&mut self.line);
        line.clear();
        line.push_str(if rapid { "G0" } else { "G1" });
        for (i, axis) in ["X", "Y", "Z"].iter().enumerate() {
            if to[i] != self.pos[i] {
                let _ = write!(line, " {axis}{}", number(to[i], 3));
            }
        }
        if de != 0.0 {
            let _ = write!(line, " E{}", number(de, 5));
        }
        if feed != self.feed {
            let _ = write!(line, " F{}", number(feed, 0));
        }
        if line.len() > 2 {
            self.emit(&line)?;
            let d = [to[0] - self.pos[0], to[1] - self.pos[1], to[2] - self.pos[2]];
            self.estimator.push(d, de, feed);
            if de > 0.0 && d.iter().any(|c| *c != 0.0) {
                self.filament_mm += de;
            }
            self.pos = to;
            self.feed = feed;
        }
        self.line = line;
        Ok(())
    }

    fn header(&mut self, layers: usize) -> io::Result<()> {
        let s = self.s;
        let flavor = match s.gcode_flavor {
            Flavor::Klipper => "klipper",
            Flavor::Marlin => "marlin",
        };
        let (w, d) = (number(s.bed_width, 3), number(s.bed_depth, 3));
        let header = format!(
            "; generated by {} {}\n; flavor = {flavor}\n; layer_height = {}\n; nozzle_diameter = {}\n; filament_diameter = {}\n; printable_area = 0x0,{w}x0,{w}x{d},0x{d}\n; total layer number = {layers}",
            crate::ENGINE_NAME,
            crate::VERSION,
            number(s.layer_height, 3),
            number(s.nozzle_diameter, 3),
            number(s.filament_diameter, 3),
        );
        self.emit(&header)
    }

    /// The header, object definitions and the start sequence.
    pub fn start(&mut self, layers: usize, objects: &[ObjectLabel]) -> Result<(), String> {
        let s = self.s;
        let io = |e: io::Error| e.to_string();
        self.header(layers).map_err(io)?;
        self.labels = objects.iter().map(|o| label_name(&o.name)).collect();
        if s.label_objects {
            match s.gcode_flavor {
                Flavor::Klipper => {
                    for (object, name) in objects.iter().zip(self.labels.clone()) {
                        let (min, max) = crate::geom::bounds(&object.hull);
                        let polygon: Vec<String> =
                            object.hull.iter().map(|p| format!("[{},{}]", number(p[0], 3), number(p[1], 3))).collect();
                        let line = format!(
                            "EXCLUDE_OBJECT_DEFINE NAME={name} CENTER={},{} POLYGON=[{}]",
                            number((min[0] + max[0]) / 2.0, 3),
                            number((min[1] + max[1]) / 2.0, 3),
                            polygon.join(",")
                        );
                        self.emit(&line).map_err(io)?;
                    }
                }
                Flavor::Marlin => self.emit(&format!("M486 T{}", objects.len())).map_err(io)?,
            }
        }
        let start = if s.start_gcode.trim().is_empty() { builtin_start(s) } else { fill_template(&s.start_gcode, s)? };
        self.block(&start).map_err(io)?;
        // Whatever the template did, the rest of the file assumes these modes.
        self.block("G90\nM83").map_err(io)?;
        if s.gcode_flavor == Flavor::Klipper {
            self.emit(&format!("SET_PRINT_STATS_INFO TOTAL_LAYER={layers}")).map_err(io)?;
        }
        Ok(())
    }

    /// Layer markers and, at the right layer, the fan.
    pub fn layer(&mut self, index: usize, top: f64, height: f64) -> io::Result<()> {
        let mut text = format!(";LAYER_CHANGE\n;Z:{}\n;HEIGHT:{}", number(top, 3), number(height, 3));
        if self.s.gcode_flavor == Flavor::Klipper {
            let _ = write!(text, "\nSET_PRINT_STATS_INFO CURRENT_LAYER={}", index + 1);
        }
        if index == self.s.fan_off_first_layers && self.s.fan_speed > 0.0 {
            let _ = write!(text, "\nM106 S{}", (self.s.fan_speed / 100.0 * 255.0).round() as u32);
        }
        self.emit(&text)
    }

    pub fn object_start(&mut self, object: usize) -> io::Result<()> {
        if !self.s.label_objects {
            return Ok(());
        }
        match self.s.gcode_flavor {
            Flavor::Klipper => {
                let line = format!("EXCLUDE_OBJECT_START NAME={}", self.labels[object]);
                self.emit(&line)
            }
            Flavor::Marlin => self.emit(&format!("M486 S{object}")),
        }
    }

    pub fn object_end(&mut self, object: usize) -> io::Result<()> {
        if !self.s.label_objects {
            return Ok(());
        }
        match self.s.gcode_flavor {
            Flavor::Klipper => {
                let line = format!("EXCLUDE_OBJECT_END NAME={}", self.labels[object]);
                self.emit(&line)
            }
            Flavor::Marlin => self.emit("M486 S-1"),
        }
    }

    pub fn comment(&mut self, text: &str) -> io::Result<()> {
        self.emit(&format!("; {text}"))
    }

    fn retract(&mut self) -> io::Result<()> {
        if !self.retracted && self.s.retraction_length > 0.0 {
            let feed = Self::feed_for(self.s.retraction_speed, f64::INFINITY);
            self.motion(false, self.pos, -self.s.retraction_length, feed)?;
            self.retracted = true;
        }
        Ok(())
    }

    fn unretract(&mut self) -> io::Result<()> {
        if self.retracted {
            let feed = Self::feed_for(self.s.retraction_speed, f64::INFINITY);
            self.motion(false, self.pos, self.s.retraction_length, feed)?;
            self.retracted = false;
        }
        Ok(())
    }

    /// Moves to `target` without extruding: retract (and hop) for long moves; up before moving
    /// across, down after.
    pub fn travel(&mut self, target: [f64; 3]) -> io::Result<()> {
        let s = self.s;
        let xy = (target[0] - self.pos[0]).hypot(target[1] - self.pos[1]);
        let z_feed = Self::feed_for(s.max_speed_z, s.max_speed_z);
        let travel_feed = Self::feed_for(s.travel_speed, s.max_speed_xy);
        let long = xy > s.retract_min_travel;
        if long {
            self.retract()?;
        }
        let hop = long && s.z_hop > 0.0;
        let up_first = hop || target[2] >= self.pos[2];
        if up_first {
            let cruise_z = if hop { (self.pos[2].max(target[2]) + s.z_hop).min(s.max_print_height) } else { target[2] };
            if (cruise_z - self.pos[2]).abs() > 1e-9 {
                self.motion(false, [self.pos[0], self.pos[1], cruise_z], 0.0, z_feed)?;
            }
        }
        if xy > 1e-9 {
            self.motion(true, [target[0], target[1], self.pos[2]], 0.0, travel_feed)?;
        }
        if (target[2] - self.pos[2]).abs() > 1e-9 {
            self.motion(false, target, 0.0, z_feed)?;
        }
        self.unretract()
    }

    /// Travels to the path's start and extrudes along it at `speed` mm/s.
    pub fn path(&mut self, path: &Path, speed: f64) -> io::Result<()> {
        if path.points.len() < 2 {
            return Ok(());
        }
        self.travel(path.points[0])?;
        if self.feature != Some(path.feature) {
            self.emit(&format!(";TYPE:{}", path.feature.name()))?;
            self.feature = Some(path.feature);
        }
        if self.width != Some(path.width) {
            self.emit(&format!(";WIDTH:{}", number(path.width, 3)))?;
            self.width = Some(path.width);
        }
        let feed = Self::feed_for(speed, self.s.max_speed_xy);
        let per_mm = cross_section(path.width, path.height) / self.filament_area * self.s.filament_flow;
        let total: f64 = path.points.windows(2).map(|p| (p[1][0] - p[0][0]).hypot(p[1][1] - p[0][1])).sum();
        let mut travelled = 0.0;
        for pair in path.points.windows(2) {
            let length = (pair[1][0] - pair[0][0]).hypot(pair[1][1] - pair[0][1]);
            if length < 1e-6 {
                continue;
            }
            // A ramped path goes in pieces of at most RAMP_STEP mm, so the flow rises smoothly.
            let pieces = if path.flow_ramp { (length / RAMP_STEP).ceil().max(1.0) as usize } else { 1 };
            for k in 1..=pieces {
                let f = k as f64 / pieces as f64;
                let to = [
                    pair[0][0] + f * (pair[1][0] - pair[0][0]),
                    pair[0][1] + f * (pair[1][1] - pair[0][1]),
                    pair[0][2] + f * (pair[1][2] - pair[0][2]),
                ];
                let piece = length / pieces as f64;
                let ramp = if path.flow_ramp && total > 0.0 { (travelled + piece / 2.0) / total } else { 1.0 };
                travelled += piece;
                if [round(to[0], 3), round(to[1], 3), round(to[2], 3)] == self.pos {
                    // Shorter than the coordinate resolution: nothing to write.
                    continue;
                }
                // Never round an extruding move down to a dry one.
                let de = (piece * per_mm * ramp).max(MIN_E);
                self.motion(false, to, de, feed)?;
            }
        }
        Ok(())
    }

    /// The end sequence and the footer; returns the totals.
    pub fn finish(mut self) -> io::Result<(W, Totals)> {
        let s = self.s;
        self.emit("; end of print")?;
        if s.end_gcode.trim().is_empty() {
            let end = builtin_end(s, self.pos[2]);
            self.block(&end)?;
        } else {
            let end = fill_template(&s.end_gcode, s).map_err(io::Error::other)?;
            self.block(&end)?;
        }
        let duration_s = self.estimator.clone().finish();
        let filament_g = self.filament_mm * self.filament_area * s.filament_density / 1000.0;
        let footer = format!(
            "; estimated printing time (normal mode) = {}\n; filament used [mm] = {:.2}\n; filament used [g] = {:.2}\n; total filament used [g] = {:.2}",
            duration(duration_s),
            self.filament_mm,
            filament_g,
            filament_g
        );
        self.emit(&footer)?;
        self.out.flush()?;
        Ok((self.out, Totals { duration_s, filament_mm: self.filament_mm, filament_g }))
    }
}

/// Klipper object names can't contain spaces; keep letters, digits, `-`, `_` and `.`.
fn label_name(name: &str) -> String {
    let cleaned: String = name.chars().map(|c| if c.is_ascii_alphanumeric() || "-_.".contains(c) { c } else { '_' }).collect();
    if cleaned.is_empty() { "object".into() } else { cleaned }
}

/// The engine's own start sequence: heat, home, wait, prime line (docs/gcode.md).
pub fn builtin_start(s: &Settings) -> String {
    let bed = number(s.bed_temperature, 0);
    let nozzle = number(s.nozzle_temperature, 0);
    let z_feed = number((s.max_speed_z.min(10.0) * 60.0).floor(), 0);
    let travel = number((s.travel_speed.min(s.max_speed_xy) * 60.0).floor(), 0);
    let prime_feed = number((25.0f64.min(s.max_speed_xy) * 60.0).floor(), 0);
    let y1 = 20.0f64.min(s.bed_depth * 0.1);
    let y2 = (y1 + 100.0).min(s.bed_depth - y1);
    let x1 = 5.0f64.min(s.bed_width * 0.1);
    let x2 = x1 + 0.5;
    let width = 1.5 * s.nozzle_diameter;
    let e = cross_section(width, 0.3) * (y2 - y1) / (std::f64::consts::PI * (s.filament_diameter / 2.0).powi(2)) * s.filament_flow;
    let e = number(e, 5);
    [
        format!("M140 S{bed}"),
        format!("M104 S{nozzle}"),
        "G28".into(),
        "G90".into(),
        "M83".into(),
        format!("M190 S{bed}"),
        format!("M109 S{nozzle}"),
        "M107".into(),
        format!("G1 Z2 F{z_feed}"),
        format!("G0 X{} Y{} F{travel}", number(x1, 3), number(y1, 3)),
        format!("G1 Z0.3 F{z_feed}"),
        format!("G1 X{} Y{} E{e} F{prime_feed}", number(x1, 3), number(y2, 3)),
        format!("G0 X{} Y{}", number(x2, 3), number(y2, 3)),
        format!("G1 X{} Y{} E{e} F{prime_feed}", number(x2, 3), number(y1, 3)),
        format!("G1 Z2 F{z_feed}"),
    ]
    .join("\n")
}

/// The engine's own end sequence: retract, lift, present the bed, heaters and motors off.
pub fn builtin_end(s: &Settings, z: f64) -> String {
    let z_feed = number((s.max_speed_z.min(10.0) * 60.0).floor(), 0);
    let travel = number((s.travel_speed.min(s.max_speed_xy) * 60.0).floor(), 0);
    let lift = (s.max_print_height - z).clamp(0.0, 10.0);
    let mut lines = Vec::new();
    if s.retraction_length > 0.0 {
        lines.push(format!("G1 E-{} F{}", number(s.retraction_length, 5), number((s.retraction_speed * 60.0).floor(), 0)));
    }
    lines.extend([
        "G91".to_string(),
        format!("G1 Z{} F{z_feed}", number(lift, 3)),
        "G90".into(),
        format!("G0 X0 Y{} F{travel}", number((s.bed_depth - 5.0).max(0.0), 3)),
        "M104 S0".into(),
        "M140 S0".into(),
        "M107".into(),
        "M84".into(),
    ]);
    lines.join("\n")
}
