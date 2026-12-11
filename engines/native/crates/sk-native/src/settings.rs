// SPDX-License-Identifier: AGPL-3.0-only
//! The engine's settings: one registry that the defaults, validation, the typed [`Settings`] and
//! the ABI's settings schema all come from (docs/settings.md).

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::json;

/// A setting's value type.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Kind {
    Bool,
    Int,
    Float,
    /// A number with an optional `%` sign.
    Percent,
    /// One of (value, label).
    Enum(&'static [(&'static str, &'static str)]),
    Text,
}

/// How advanced a setting is (the ABI's `mode`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Simple,
    Advanced,
    Expert,
}

/// One entry of the registry.
#[derive(Debug, Clone, Copy)]
pub struct Def {
    pub key: &'static str,
    pub kind: Kind,
    pub unit: Option<&'static str>,
    pub default: &'static str,
    pub min: Option<f64>,
    pub max: Option<f64>,
    pub label: &'static str,
    pub tooltip: &'static str,
    pub group: &'static str,
    pub mode: Mode,
    /// The SlicerKit common setting this key is (docs/engines.md › Common settings).
    pub common: Option<&'static str>,
}

const FLAVORS: &[(&str, &str)] = &[("klipper", "Klipper"), ("marlin", "Marlin")];
const SEAMS: &[(&str, &str)] = &[("aligned", "Aligned"), ("rear", "Rear")];

#[allow(clippy::too_many_arguments)]
const fn def(
    key: &'static str,
    kind: Kind,
    unit: Option<&'static str>,
    default: &'static str,
    range: (Option<f64>, Option<f64>),
    label: &'static str,
    tooltip: &'static str,
    group: &'static str,
    mode: Mode,
    common: Option<&'static str>,
) -> Def {
    Def { key, kind, unit, default, min: range.0, max: range.1, label, tooltip, group, mode, common }
}

const MM: Option<&str> = Some("mm");
const MMS: Option<&str> = Some("mm/s");
const C: Option<&str> = Some("°C");
const fn r(min: f64, max: f64) -> (Option<f64>, Option<f64>) {
    (Some(min), Some(max))
}
const NONE: (Option<f64>, Option<f64>) = (None, None);
use Kind::*;
use Mode::*;

static REGISTRY: &[Def] = &[
    // Printer.
    def(
        "gcode_flavor",
        Enum(FLAVORS),
        None,
        "klipper",
        NONE,
        "G-code flavor",
        "The firmware the G-code is written for.",
        "printer",
        Simple,
        None,
    ),
    def("bed_width", Float, MM, "235", r(10.0, 2000.0), "Bed width", "Printable width (X) from the origin.", "printer", Simple, None),
    def("bed_depth", Float, MM, "235", r(10.0, 2000.0), "Bed depth", "Printable depth (Y) from the origin.", "printer", Simple, None),
    def(
        "max_print_height",
        Float,
        MM,
        "250",
        r(1.0, 2000.0),
        "Maximum print height",
        "The highest Z the nozzle can print at.",
        "printer",
        Simple,
        None,
    ),
    def("nozzle_diameter", Float, MM, "0.4", r(0.1, 2.0), "Nozzle diameter", "", "printer", Simple, None),
    def("max_speed_xy", Float, MMS, "300", r(1.0, 2000.0), "Maximum XY speed", "No move is faster than this.", "printer", Advanced, None),
    def("max_speed_z", Float, MMS, "10", r(0.1, 200.0), "Maximum Z speed", "", "printer", Advanced, None),
    def(
        "max_acceleration",
        Float,
        Some("mm/s²"),
        "3000",
        r(10.0, 100_000.0),
        "Maximum acceleration",
        "Used for the time estimate.",
        "printer",
        Advanced,
        None,
    ),
    def(
        "square_corner_velocity",
        Float,
        MMS,
        "5",
        r(0.0, 100.0),
        "Square corner velocity",
        "Speed through a 90° corner, for the time estimate.",
        "printer",
        Expert,
        None,
    ),
    def("max_nozzle_temperature", Float, C, "260", r(0.0, 500.0), "Maximum nozzle temperature", "", "printer", Advanced, None),
    def("max_bed_temperature", Float, C, "110", r(0.0, 200.0), "Maximum bed temperature", "", "printer", Advanced, None),
    def(
        "retraction_length",
        Float,
        MM,
        "0.8",
        r(0.0, 20.0),
        "Retraction length",
        "Filament pulled back before a travel move.",
        "printer",
        Simple,
        None,
    ),
    def("retraction_speed", Float, MMS, "40", r(1.0, 200.0), "Retraction speed", "", "printer", Advanced, None),
    def(
        "retract_min_travel",
        Float,
        MM,
        "1",
        r(0.0, 100.0),
        "Minimum travel for retraction",
        "Shorter travel moves don't retract.",
        "printer",
        Advanced,
        None,
    ),
    def("z_hop", Float, MM, "0", r(0.0, 10.0), "Z hop", "Lift while travelling after a retraction.", "printer", Advanced, None),
    def(
        "start_gcode",
        Text,
        None,
        "",
        NONE,
        "Start G-code",
        "Runs before the print; {key} inserts a setting. Empty uses the engine's own.",
        "printer",
        Expert,
        None,
    ),
    def(
        "end_gcode",
        Text,
        None,
        "",
        NONE,
        "End G-code",
        "Runs after the print; {key} inserts a setting. Empty uses the engine's own.",
        "printer",
        Expert,
        None,
    ),
    // Filament.
    def("filament_diameter", Float, MM, "1.75", r(1.0, 3.5), "Filament diameter", "", "filament", Simple, None),
    def(
        "filament_density",
        Float,
        Some("g/cm³"),
        "1.24",
        r(0.5, 5.0),
        "Filament density",
        "For the filament weight.",
        "filament",
        Advanced,
        None,
    ),
    def("filament_flow", Float, None, "1", r(0.5, 1.5), "Flow ratio", "Multiplies every extrusion amount.", "filament", Advanced, None),
    def("nozzle_temperature", Float, C, "210", r(150.0, 350.0), "Nozzle temperature", "", "filament", Simple, Some("nozzle_temperature")),
    def("bed_temperature", Float, C, "60", r(0.0, 150.0), "Bed temperature", "", "filament", Simple, Some("bed_temperature")),
    def(
        "fan_speed",
        Percent,
        Some("%"),
        "100",
        r(0.0, 100.0),
        "Fan speed",
        "Part cooling fan from the layer below on.",
        "filament",
        Advanced,
        None,
    ),
    def("fan_off_first_layers", Int, None, "1", r(0.0, 100.0), "No fan for the first layers", "", "filament", Advanced, None),
    // Process.
    def("layer_height", Float, MM, "0.2", r(0.04, 1.0), "Layer height", "", "process", Simple, Some("layer_height")),
    def("first_layer_height", Float, MM, "0.2", r(0.04, 1.0), "First layer height", "", "process", Simple, Some("first_layer_height")),
    def("line_width", Float, MM, "0.45", r(0.1, 2.0), "Line width", "", "process", Advanced, None),
    def("wall_count", Int, None, "2", r(1.0, 20.0), "Walls", "", "process", Simple, Some("wall_count")),
    def(
        "bottom_layers",
        Int,
        None,
        "3",
        r(0.0, 50.0),
        "Bottom layers",
        "Solid layers at the bottom of each object.",
        "process",
        Simple,
        Some("bottom_layers"),
    ),
    def("top_layers", Int, None, "0", r(0.0, 50.0), "Top layers", "Not supported yet: must be 0.", "process", Simple, Some("top_layers")),
    def(
        "infill_density",
        Percent,
        Some("%"),
        "0%",
        r(0.0, 100.0),
        "Infill density",
        "Not supported yet: must be 0%.",
        "process",
        Simple,
        Some("infill_density"),
    ),
    def(
        "spiral_vase",
        Bool,
        None,
        "0",
        NONE,
        "Spiral vase",
        "One continuous outer wall rising in a spiral, after the bottom layers.",
        "process",
        Simple,
        None,
    ),
    def("seam_position", Enum(SEAMS), None, "aligned", NONE, "Seam position", "", "process", Simple, Some("seam_position")),
    def("first_layer_speed", Float, MMS, "30", r(1.0, 1000.0), "First layer speed", "", "process", Advanced, None),
    def("outer_wall_speed", Float, MMS, "60", r(1.0, 1000.0), "Outer wall speed", "", "process", Advanced, None),
    def("inner_wall_speed", Float, MMS, "80", r(1.0, 1000.0), "Inner wall speed", "", "process", Advanced, None),
    def("solid_infill_speed", Float, MMS, "80", r(1.0, 1000.0), "Solid infill speed", "", "process", Advanced, None),
    def("travel_speed", Float, MMS, "150", r(1.0, 2000.0), "Travel speed", "", "process", Advanced, None),
    def(
        "label_objects",
        Bool,
        None,
        "1",
        NONE,
        "Label objects",
        "Object labels so the firmware can skip one (Klipper EXCLUDE_OBJECT, Marlin M486).",
        "process",
        Advanced,
        None,
    ),
];

/// Every setting the engine knows.
pub fn registry() -> &'static [Def] {
    REGISTRY
}

pub fn find(key: &str) -> Option<&'static Def> {
    REGISTRY.iter().find(|d| d.key == key)
}

/// Every key with its default value.
pub fn defaults() -> BTreeMap<String, String> {
    REGISTRY.iter().map(|d| (d.key.to_string(), d.default.to_string())).collect()
}

/// How serious an issue is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    Error,
    Warning,
    Info,
}

/// A problem with a configuration (the ABI's `validate_config` issue).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Issue {
    pub key: Option<String>,
    pub severity: Severity,
    pub message: String,
}

impl Issue {
    fn error(key: &str, message: String) -> Issue {
        Issue { key: Some(key.to_string()), severity: Severity::Error, message }
    }
}

fn parse_bool(v: &str) -> Option<bool> {
    match v.trim() {
        "1" | "true" | "True" | "TRUE" => Some(true),
        "0" | "false" | "False" | "FALSE" => Some(false),
        _ => None,
    }
}

fn parse_number(def: &Def, raw: &str) -> Result<f64, String> {
    let text = raw.trim();
    let text = if def.kind == Percent { text.strip_suffix('%').unwrap_or(text).trim() } else { text };
    let value: f64 = text.parse().map_err(|_| format!("'{raw}' isn't a number"))?;
    if !value.is_finite() {
        return Err(format!("'{raw}' isn't a finite number"));
    }
    if def.kind == Int && value.fract() != 0.0 {
        return Err(format!("'{raw}' isn't a whole number"));
    }
    if let Some(min) = def.min {
        if value < min {
            return Err(format!("{value} is below the minimum {min}"));
        }
    }
    if let Some(max) = def.max {
        if value > max {
            return Err(format!("{value} is above the maximum {max}"));
        }
    }
    Ok(value)
}

fn check_value(def: &Def, raw: &str) -> Result<(), String> {
    match def.kind {
        Bool => parse_bool(raw).map(|_| ()).ok_or_else(|| format!("'{raw}' isn't 0 or 1")),
        Int | Float | Percent => parse_number(def, raw).map(|_| ()),
        Enum(values) => values
            .iter()
            .any(|(v, _)| *v == raw.trim())
            .then_some(())
            .ok_or_else(|| format!("'{raw}' isn't one of {}", values.iter().map(|(v, _)| *v).collect::<Vec<_>>().join(", "))),
        Text => Ok(()),
    }
}

/// Every issue with a flat configuration: unknown keys, bad values, and rules across settings.
/// Missing keys take their defaults.
pub fn validate(config: &BTreeMap<String, String>) -> Vec<Issue> {
    let mut issues = Vec::new();
    for (key, value) in config {
        match find(key) {
            None => issues.push(Issue::error(key, format!("unknown setting '{key}'"))),
            Some(def) => {
                if let Err(message) = check_value(def, value) {
                    issues.push(Issue::error(key, format!("{}: {message}", def.label)));
                }
            }
        }
    }
    if issues.is_empty() {
        if let Ok(s) = Settings::parse(config) {
            issues.extend(s.cross_checks());
        }
    }
    issues
}

/// Typed settings for one slice.
#[derive(Debug, Clone, PartialEq)]
pub struct Settings {
    pub gcode_flavor: Flavor,
    pub bed_width: f64,
    pub bed_depth: f64,
    pub max_print_height: f64,
    pub nozzle_diameter: f64,
    pub max_speed_xy: f64,
    pub max_speed_z: f64,
    pub max_acceleration: f64,
    pub square_corner_velocity: f64,
    pub max_nozzle_temperature: f64,
    pub max_bed_temperature: f64,
    pub retraction_length: f64,
    pub retraction_speed: f64,
    pub retract_min_travel: f64,
    pub z_hop: f64,
    pub start_gcode: String,
    pub end_gcode: String,
    pub filament_diameter: f64,
    pub filament_density: f64,
    pub filament_flow: f64,
    pub nozzle_temperature: f64,
    pub bed_temperature: f64,
    /// 0–100.
    pub fan_speed: f64,
    pub fan_off_first_layers: usize,
    pub layer_height: f64,
    pub first_layer_height: f64,
    pub line_width: f64,
    pub wall_count: usize,
    pub bottom_layers: usize,
    pub top_layers: usize,
    /// 0–100.
    pub infill_density: f64,
    pub spiral_vase: bool,
    pub seam_position: crate::plan::SeamPosition,
    pub first_layer_speed: f64,
    pub outer_wall_speed: f64,
    pub inner_wall_speed: f64,
    pub solid_infill_speed: f64,
    pub travel_speed: f64,
    pub label_objects: bool,
    /// Every key with its value as given (defaults filled in), for templates and hashing.
    pub values: BTreeMap<String, String>,
}

/// The firmware dialect.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Flavor {
    Klipper,
    Marlin,
}

impl Settings {
    /// Typed settings from a flat configuration; every issue if it isn't valid.
    pub fn from_map(config: &BTreeMap<String, String>) -> Result<Settings, Vec<Issue>> {
        let issues: Vec<Issue> = validate(config).into_iter().filter(|i| i.severity == Severity::Error).collect();
        if !issues.is_empty() {
            return Err(issues);
        }
        Settings::parse(config).map_err(|e| vec![e])
    }

    fn parse(config: &BTreeMap<String, String>) -> Result<Settings, Issue> {
        let mut values = defaults();
        for (k, v) in config {
            values.insert(k.clone(), v.clone());
        }
        let raw = |key: &str| values.get(key).map(String::as_str).unwrap_or("");
        let number = |key: &str| -> Result<f64, Issue> {
            let def = find(key).expect("registry key");
            parse_number(def, raw(key)).map_err(|m| Issue::error(key, format!("{}: {m}", def.label)))
        };
        let count = |key: &str| number(key).map(|v| v as usize);
        let flag = |key: &str| parse_bool(raw(key)).ok_or_else(|| Issue::error(key, format!("'{}' isn't 0 or 1", raw(key))));
        Ok(Settings {
            gcode_flavor: match raw("gcode_flavor").trim() {
                "klipper" => Flavor::Klipper,
                "marlin" => Flavor::Marlin,
                other => return Err(Issue::error("gcode_flavor", format!("'{other}' isn't klipper or marlin"))),
            },
            bed_width: number("bed_width")?,
            bed_depth: number("bed_depth")?,
            max_print_height: number("max_print_height")?,
            nozzle_diameter: number("nozzle_diameter")?,
            max_speed_xy: number("max_speed_xy")?,
            max_speed_z: number("max_speed_z")?,
            max_acceleration: number("max_acceleration")?,
            square_corner_velocity: number("square_corner_velocity")?,
            max_nozzle_temperature: number("max_nozzle_temperature")?,
            max_bed_temperature: number("max_bed_temperature")?,
            retraction_length: number("retraction_length")?,
            retraction_speed: number("retraction_speed")?,
            retract_min_travel: number("retract_min_travel")?,
            z_hop: number("z_hop")?,
            start_gcode: raw("start_gcode").replace("\\n", "\n"),
            end_gcode: raw("end_gcode").replace("\\n", "\n"),
            filament_diameter: number("filament_diameter")?,
            filament_density: number("filament_density")?,
            filament_flow: number("filament_flow")?,
            nozzle_temperature: number("nozzle_temperature")?,
            bed_temperature: number("bed_temperature")?,
            fan_speed: number("fan_speed")?,
            fan_off_first_layers: count("fan_off_first_layers")?,
            layer_height: number("layer_height")?,
            first_layer_height: number("first_layer_height")?,
            line_width: number("line_width")?,
            wall_count: count("wall_count")?,
            bottom_layers: count("bottom_layers")?,
            top_layers: count("top_layers")?,
            infill_density: number("infill_density")?,
            spiral_vase: flag("spiral_vase")?,
            seam_position: match raw("seam_position").trim() {
                "rear" => crate::plan::SeamPosition::Rear,
                "aligned" => crate::plan::SeamPosition::Aligned,
                other => return Err(Issue::error("seam_position", format!("'{other}' isn't aligned or rear"))),
            },
            first_layer_speed: number("first_layer_speed")?,
            outer_wall_speed: number("outer_wall_speed")?,
            inner_wall_speed: number("inner_wall_speed")?,
            solid_infill_speed: number("solid_infill_speed")?,
            travel_speed: number("travel_speed")?,
            label_objects: flag("label_objects")?,
            values,
        })
    }

    fn cross_checks(&self) -> Vec<Issue> {
        let mut issues = Vec::new();
        let n = self.nozzle_diameter;
        if self.line_width < 0.6 * n || self.line_width > 2.0 * n {
            issues.push(Issue::error(
                "line_width",
                format!("Line width {} mm should be between {:.2} and {:.2} mm for a {n} mm nozzle", self.line_width, 0.6 * n, 2.0 * n),
            ));
        }
        for (key, h) in [("layer_height", self.layer_height), ("first_layer_height", self.first_layer_height)] {
            if h > 0.8 * n {
                issues.push(Issue::error(key, format!("{h} mm is more than 80% of the {n} mm nozzle")));
            }
        }
        if self.nozzle_temperature > self.max_nozzle_temperature {
            issues.push(Issue::error(
                "nozzle_temperature",
                format!("{} °C is above the printer's {} °C", self.nozzle_temperature, self.max_nozzle_temperature),
            ));
        }
        if self.bed_temperature > self.max_bed_temperature {
            issues.push(Issue::error(
                "bed_temperature",
                format!("{} °C is above the printer's {} °C", self.bed_temperature, self.max_bed_temperature),
            ));
        }
        if self.spiral_vase && self.wall_count < 1 {
            issues.push(Issue::error("wall_count", "Spiral vase needs at least one wall".into()));
        }
        issues
    }

    /// What this engine can't slice yet, naming the settings, or `None`.
    pub fn unsupported(&self) -> Option<String> {
        let mut reasons = Vec::new();
        if self.infill_density > 0.0 {
            reasons.push("infill_density: sparse infill isn't supported yet (only 0%)");
        }
        if self.top_layers > 0 {
            reasons.push("top_layers: top solid layers aren't supported yet (only 0)");
        }
        (!reasons.is_empty()).then(|| reasons.join("; "))
    }
}

fn kind_name(kind: Kind) -> &'static str {
    match kind {
        Bool => "bool",
        Int => "int",
        Float => "float",
        Percent => "percent",
        Enum(_) => "enum",
        Text => "string",
    }
}

/// The ABI's `settings_schema_json` document, generated from the registry.
pub fn schema_json() -> String {
    let mut groups: Vec<(&str, Vec<serde_json::Value>)> = Vec::new();
    for def in REGISTRY {
        let setting = json!({
            "key": def.key,
            "type": kind_name(def.kind),
            "unit": def.unit,
            "default": def.default,
            "min": def.min,
            "max": def.max,
            "enum": match def.kind {
                Enum(values) => Some(values.iter().map(|(v, l)| json!({"value": v, "label": l})).collect::<Vec<_>>()),
                _ => None,
            },
            "label": def.label,
            "tooltip": (!def.tooltip.is_empty()).then_some(def.tooltip),
            "category": def.group,
            "mode": match def.mode { Simple => "simple", Advanced => "advanced", Expert => "expert" },
            "common": def.common,
        });
        match groups.iter_mut().find(|(g, _)| *g == def.group) {
            Some((_, list)) => list.push(setting),
            None => groups.push((def.group, vec![setting])),
        }
    }
    let label = |g: &str| match g {
        "printer" => "Printer",
        "filament" => "Filament",
        _ => "Process",
    };
    json!({
        "version": format!("{}-{}", crate::VERSION, REGISTRY.len()),
        "groups": groups.into_iter().map(|(id, settings)| json!({"id": id, "label": label(id), "settings": settings})).collect::<Vec<_>>(),
    })
    .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn registry_builders_and_parsers() {
        // The registry is built at compile time; build one entry at run time too.
        let d = def("k", Int, MM, "1", r(0.0, 2.0), "K", "", "process", Expert, None);
        assert_eq!((d.min, d.max, d.mode), (Some(0.0), Some(2.0), Expert));
        assert!(parse_number(&d, "1.5").is_err());
        assert!(parse_number(&d, "3").is_err());
        assert!(parse_number(&d, "-1").is_err());
        assert!(parse_number(&d, "inf").is_err());
        assert_eq!(parse_bool("TRUE"), Some(true));
        assert_eq!(parse_bool("False"), Some(false));
        assert_eq!(kind_name(Bool), "bool");
        let mut config = defaults();
        config.insert("bed_temperature".into(), "120".into());
        assert!(validate(&config).iter().any(|i| i.key.as_deref() == Some("bed_temperature")));
    }
}
