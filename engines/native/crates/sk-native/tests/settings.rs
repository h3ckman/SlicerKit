// SPDX-License-Identifier: AGPL-3.0-only
//! Settings and profiles (docs/settings.md).

use std::collections::BTreeMap;

use sk_native::profiles::{self, ProfileKind, Selection};
use sk_native::settings::{self, Settings, Severity};

fn map(pairs: &[(&str, &str)]) -> BTreeMap<String, String> {
    let mut m = settings::defaults();
    for (k, v) in pairs {
        m.insert(k.to_string(), v.to_string());
    }
    m
}

#[test]
fn defaults_are_complete_and_valid() {
    let defaults = settings::defaults();
    assert_eq!(defaults.len(), settings::registry().len());
    assert!(settings::validate(&defaults).is_empty(), "{:?}", settings::validate(&defaults));
    let s = Settings::from_map(&defaults).unwrap();
    assert_eq!(s.layer_height, 0.2);
    assert!(!s.spiral_vase);
}

#[test]
fn every_setting_has_a_label_group_and_mode() {
    for def in settings::registry() {
        assert!(!def.label.is_empty() && !def.group.is_empty(), "{}", def.key);
    }
    // Common settings are mapped (docs/engines.md › Common settings).
    let common: Vec<&str> = settings::registry().iter().filter_map(|d| d.common).collect();
    for key in [
        "layer_height",
        "first_layer_height",
        "wall_count",
        "bottom_layers",
        "top_layers",
        "infill_density",
        "seam_position",
        "nozzle_temperature",
        "bed_temperature",
    ] {
        assert!(common.contains(&key), "{key}");
    }
}

#[test]
fn bad_values_are_errors() {
    let issues = settings::validate(&map(&[("layer_height", "thick")]));
    assert_eq!(issues.len(), 1);
    assert_eq!(issues[0].key.as_deref(), Some("layer_height"));
    assert_eq!(issues[0].severity, Severity::Error);
    assert!(!settings::validate(&map(&[("wall_count", "-1")])).is_empty());
    assert!(!settings::validate(&map(&[("gcode_flavor", "reprap")])).is_empty());
    assert!(!settings::validate(&map(&[("spiral_vase", "maybe")])).is_empty());
    assert!(!settings::validate(&map(&[("no_such_key", "1")])).is_empty());
    assert!(Settings::from_map(&map(&[("layer_height", "thick")])).is_err());
}

#[test]
fn cross_setting_rules() {
    assert!(!settings::validate(&map(&[("line_width", "1.2")])).is_empty());
    assert!(!settings::validate(&map(&[("layer_height", "0.36")])).is_empty());
    assert!(!settings::validate(&map(&[("nozzle_temperature", "300")])).is_empty());
    assert!(!settings::validate(&map(&[("spiral_vase", "1"), ("wall_count", "0")])).is_empty());
}

#[test]
fn n0_reports_what_it_cannot_slice() {
    let s = Settings::from_map(&map(&[("infill_density", "15%")])).unwrap();
    assert!(s.unsupported().unwrap().contains("infill_density"));
    let s = Settings::from_map(&map(&[("top_layers", "4")])).unwrap();
    assert!(s.unsupported().unwrap().contains("top_layers"));
    assert!(Settings::from_map(&settings::defaults()).unwrap().unsupported().is_none());
}

#[test]
fn schema_document_matches_the_registry() {
    let schema: serde_json::Value = serde_json::from_str(&settings::schema_json()).unwrap();
    let count: usize = schema["groups"].as_array().unwrap().iter().map(|g| g["settings"].as_array().unwrap().len()).sum();
    assert_eq!(count, settings::registry().len());
    assert!(schema["version"].is_string());
}

#[test]
fn profiles_load_and_resolve() {
    let dir = tempfile::tempdir().unwrap();
    let write = |name: &str, body: &str| std::fs::write(dir.path().join(name), body).unwrap();
    write(
        "a-printer.json",
        r#"{"type":"printer","id":"ender","name":"Ender-3 Pro","vendor":"Creality","model":"Ender-3 Pro","settings":{"bed_width":"235","gcode_flavor":"klipper"}}"#,
    );
    write("b-process.json", r#"{"type":"process","id":"vase","name":"Vase 0.2","settings":{"spiral_vase":"1","layer_height":"0.2"}}"#);
    write("c-pla.json", r#"{"type":"filament","id":"pla","name":"PLA","settings":{"nozzle_temperature":"205"}}"#);
    write("d-broken.json", "{ nope");
    write("notes.txt", "ignored");
    let catalog = profiles::load_folder(dir.path()).unwrap();
    assert_eq!(catalog.profiles.len(), 3);
    assert_eq!(catalog.warnings.len(), 1);
    assert_eq!(catalog.of(ProfileKind::Printer).count(), 1);
    let json: serde_json::Value = serde_json::from_str(&catalog.to_json()).unwrap();
    assert_eq!(json["printers"][0]["id"], "ender");
    assert_eq!(json["printers"][0]["vendor"], "Creality");

    let selection = Selection {
        printer: "ender".into(),
        process: "vase".into(),
        filaments: vec!["pla".into()],
        overrides: BTreeMap::from([("wall_count".to_string(), "1".to_string())]),
    };
    let resolved = profiles::resolve(&catalog, &selection).unwrap();
    assert_eq!(resolved["spiral_vase"], "1");
    assert_eq!(resolved["nozzle_temperature"], "205");
    assert_eq!(resolved["wall_count"], "1");
    assert_eq!(resolved.len(), settings::registry().len());

    let mut unknown = selection.clone();
    unknown.overrides.insert("bogus".into(), "1".into());
    assert!(profiles::resolve(&catalog, &unknown).is_err());
    let mut missing = selection.clone();
    missing.printer = "nope".into();
    assert!(profiles::resolve(&catalog, &missing).is_err());
    let mut two = selection;
    two.filaments.push("pla".into());
    assert!(profiles::resolve(&catalog, &two).is_err());
}

#[test]
fn a_printer_names_what_it_starts_with() {
    let dir = tempfile::tempdir().unwrap();
    let write = |name: &str, body: &str| std::fs::write(dir.path().join(name), body).unwrap();
    write("a.json", r#"{"type":"printer","id":"good","name":"Good","default_process":"fast","default_filament":"pla","settings":{}}"#);
    write("b.json", r#"{"type":"printer","id":"bad","name":"Bad","default_process":"fast","default_filament":"nowhere","settings":{}}"#);
    write("c.json", r#"{"type":"printer","id":"none","name":"None","settings":{}}"#);
    write("d.json", r#"{"type":"process","id":"fast","name":"Fast","compatible_printers":["good"],"settings":{}}"#);
    write("e.json", r#"{"type":"filament","id":"pla","name":"PLA","settings":{}}"#);
    let catalog = profiles::load_folder(dir.path()).unwrap();
    let json: serde_json::Value = serde_json::from_str(&catalog.to_json()).unwrap();
    assert_eq!(json["printers"][0]["default_process"], "fast");
    assert_eq!(json["printers"][0]["default_filament"], "pla");
    // Not meant for the printer, not in the folder, not named: null, and the first two are warnings.
    for printer in [1, 2] {
        assert!(json["printers"][printer]["default_process"].is_null());
        assert!(json["printers"][printer]["default_filament"].is_null());
    }
    assert_eq!(catalog.warnings.len(), 2, "{:?}", catalog.warnings);
}

#[test]
fn a_printer_says_how_big_its_bed_is() {
    let dir = tempfile::tempdir().unwrap();
    let write = |name: &str, settings: &str| {
        let id = name.trim_end_matches(".json");
        let body = format!(r#"{{"type":"printer","id":"{id}","name":"{id}","settings":{settings}}}"#);
        std::fs::write(dir.path().join(name), body).unwrap();
    };
    write("a.json", r#"{"bed_width":"235","bed_depth":"220.5","max_print_height":"250"}"#);
    write("b.json", r#"{"bed_width":"235"}"#);
    write("c.json", "{}");
    let catalog = profiles::load_folder(dir.path()).unwrap();
    let json: serde_json::Value = serde_json::from_str(&catalog.to_json()).unwrap();
    assert_eq!(json["printers"][0]["bed_outline"], serde_json::json!([[0.0, 0.0], [235.0, 0.0], [235.0, 220.5], [0.0, 220.5]]));
    assert_eq!(json["printers"][0]["printable_height"], 250.0);
    // The settings' own defaults aren't the profile's word: half a bed, or none, is left out.
    for printer in [1, 2] {
        assert!(json["printers"][printer]["bed_outline"].is_null());
        assert!(json["printers"][printer]["printable_height"].is_null());
    }
}

#[test]
fn duplicate_profile_ids_are_an_error() {
    let dir = tempfile::tempdir().unwrap();
    for name in ["a.json", "b.json"] {
        std::fs::write(dir.path().join(name), r#"{"type":"process","id":"same","name":"x","settings":{}}"#).unwrap();
    }
    assert!(profiles::load_folder(dir.path()).is_err());
}

#[test]
fn the_bundled_profiles_are_valid() {
    let folder = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../profiles");
    let catalog = profiles::load_folder(&folder).unwrap();
    assert!(catalog.warnings.is_empty(), "{:?}", catalog.warnings);
    assert!(catalog.of(ProfileKind::Printer).count() >= 2);
    for printer in catalog.of(ProfileKind::Printer) {
        assert_eq!(printer.default_process.as_deref(), Some("0.20mm-shell"));
        assert_eq!(printer.default_filament.as_deref(), Some("generic-pla"));
        for key in ["bed_width", "bed_depth", "max_print_height"] {
            assert!(printer.settings.contains_key(key), "{} doesn't say its {key}", printer.id);
        }
        for process in catalog.of(ProfileKind::Process) {
            let selection = Selection {
                printer: printer.id.clone(),
                process: process.id.clone(),
                filaments: vec!["generic-pla".into()],
                overrides: BTreeMap::new(),
            };
            let resolved = profiles::resolve(&catalog, &selection).unwrap();
            assert!(settings::validate(&resolved).iter().all(|i| i.severity != Severity::Error), "{} + {}", printer.id, process.id);
        }
    }
}
