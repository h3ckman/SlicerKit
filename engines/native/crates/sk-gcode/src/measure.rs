// SPDX-License-Identifier: AGPL-3.0-only
//! Measurements of a G-code file, the same for every slicer (docs/bench.md › gcode).

use std::collections::BTreeMap;

use serde::Serialize;

use crate::feature;
use crate::motion::{Estimator, MotionLimits};
use crate::parse::{Event, Parser};

/// What [`measure`] needs beyond the file.
#[derive(Debug, Clone, Copy)]
pub struct MeasureOptions {
    pub filament_diameter: f64,
    /// g/cm³.
    pub filament_density: f64,
    pub motion: MotionLimits,
}

/// An axis-aligned box.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct Bounds {
    pub min: [f64; 3],
    pub max: [f64; 3],
}

impl Bounds {
    fn include(this: &mut Option<Bounds>, p: [f64; 3]) {
        match this {
            None => *this = Some(Bounds { min: p, max: p }),
            Some(b) => {
                for i in 0..3 {
                    b.min[i] = b.min[i].min(p[i]);
                    b.max[i] = b.max[i].max(p[i]);
                }
            }
        }
    }
}

/// Totals for one feature.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct FeatureTotals {
    pub extrude_mm: f64,
    pub filament_mm: f64,
    pub moves: u64,
}

/// What the slicer wrote about its own file.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Reported {
    pub duration_s: Option<f64>,
    pub filament_mm: Option<f64>,
    pub filament_g: Option<f64>,
}

/// Measurements of one file.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Measurements {
    pub bytes: u64,
    pub lines: u64,
    pub generator: Option<String>,
    pub layers: u64,
    pub moves: u64,
    pub extrude_moves: u64,
    pub travel_moves: u64,
    pub retractions: u64,
    /// XY(Z) length of extruding moves, mm.
    pub extrude_mm: f64,
    /// XY length of moves that don't extrude, mm.
    pub travel_mm: f64,
    /// Filament pushed by extruding moves (retract/unretract pairs excluded), mm.
    pub filament_mm: f64,
    pub filament_g: f64,
    /// Our time model applied to the file.
    pub estimated_time_s: f64,
    pub max_feed_mm_s: f64,
    /// Extent of the extruding moves.
    pub bounds: Option<Bounds>,
    pub features: BTreeMap<String, FeatureTotals>,
    pub reported: Reported,
}

fn parse_duration(text: &str) -> Option<f64> {
    let mut seconds = 0.0;
    let mut matched = false;
    for token in text.split_whitespace() {
        let unit = token.chars().last()?;
        let value: f64 = token[..token.len() - unit.len_utf8()].parse().ok()?;
        seconds += value
            * match unit {
                'd' => 86_400.0,
                'h' => 3_600.0,
                'm' => 60.0,
                's' => 1.0,
                _ => return None,
            };
        matched = true;
    }
    matched.then_some(seconds)
}

fn sum_list(text: &str) -> Option<f64> {
    let mut total = 0.0;
    let mut any = false;
    for part in text.split([',', ';']) {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        total += part.parse::<f64>().ok()?;
        any = true;
    }
    any.then_some(total)
}

/// Measures a whole file.
pub fn measure(text: &str, options: &MeasureOptions) -> Measurements {
    let mut m = Measurements { bytes: text.len() as u64, ..Default::default() };
    let mut parser = Parser::new();
    let mut estimator = Estimator::new(options.motion);
    let mut current_feature = String::from("unknown");
    let mut layer_markers = 0u64;
    let mut z_layers = 0u64;
    let mut last_extrude_z: Option<f64> = None;
    let area = std::f64::consts::PI * (options.filament_diameter / 2.0).powi(2);

    for line in text.lines() {
        m.lines += 1;
        parser.line(line, |event| match event {
            Event::Move { from, to, de, feed } => {
                let d = [to[0] - from[0], to[1] - from[1], to[2] - from[2]];
                let xy = d[0].hypot(d[1]);
                let length = (xy * xy + d[2] * d[2]).sqrt();
                estimator.push(d, de, feed);
                if length < 1e-12 {
                    if de < 0.0 {
                        m.retractions += 1;
                    }
                    return;
                }
                m.moves += 1;
                m.max_feed_mm_s = m.max_feed_mm_s.max(feed / 60.0);
                if de > 0.0 {
                    m.extrude_moves += 1;
                    m.extrude_mm += length;
                    m.filament_mm += de;
                    Bounds::include(&mut m.bounds, from);
                    Bounds::include(&mut m.bounds, to);
                    let totals = m.features.entry(current_feature.clone()).or_default();
                    totals.extrude_mm += length;
                    totals.filament_mm += de;
                    totals.moves += 1;
                    if last_extrude_z.is_none_or(|z| to[2] > z + 1e-6) {
                        z_layers += 1;
                    }
                    last_extrude_z = Some(last_extrude_z.map_or(to[2], |z| z.max(to[2])));
                } else {
                    m.travel_moves += 1;
                    m.travel_mm += xy;
                }
            }
            Event::Dwell(seconds) => estimator.dwell(seconds),
            Event::Limits { acceleration, square_corner_velocity } => {
                if let Some(a) = acceleration {
                    estimator.set_acceleration(a);
                }
                if let Some(v) = square_corner_velocity {
                    estimator.set_square_corner_velocity(v);
                }
            }
            Event::LayerChange => layer_markers += 1,
            Event::Feature(name) => current_feature = feature::normalise(name),
            Event::Comment(comment) => read_metadata(comment, &mut m),
            _ => {}
        });
    }
    m.layers = if layer_markers > 0 { layer_markers } else { z_layers };
    m.filament_g = m.filament_mm * area * options.filament_density / 1000.0;
    m.estimated_time_s = estimator.finish();
    m
}

fn read_metadata(comment: &str, m: &mut Measurements) {
    let lowered = comment.to_ascii_lowercase();
    if let Some(rest) = lowered.strip_prefix("generated by ") {
        let original = &comment[comment.len() - rest.len()..];
        let generator = original.split(" on ").next().unwrap_or(original).trim();
        m.generator = Some(generator.to_string());
        return;
    }
    if let Some(i) = lowered.find("total estimated time:") {
        m.reported.duration_s = parse_duration(comment[i + "total estimated time:".len()..].trim());
        return;
    }
    let Some((key, value)) = comment.split_once(" = ").or_else(|| comment.split_once(':')) else { return };
    let value = value.trim();
    match key.trim().to_ascii_lowercase().as_str() {
        "estimated printing time (normal mode)" => m.reported.duration_s = parse_duration(value),
        "filament used [mm]" => m.reported.filament_mm = sum_list(value),
        "filament used [g]" if m.reported.filament_g.is_none() => m.reported.filament_g = sum_list(value),
        "total filament used [g]" => m.reported.filament_g = sum_list(value),
        _ => {}
    }
}
