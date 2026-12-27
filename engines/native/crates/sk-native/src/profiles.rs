// SPDX-License-Identifier: AGPL-3.0-only
//! Profile folders, the catalog, and resolving a selection to a flat configuration
//! (docs/settings.md › Profile files).

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::path::Path;

use serde::{Deserialize, Serialize};
use serde_json::json;
use sha2::{Digest, Sha256};

use crate::settings;

/// Printer, process or filament.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ProfileKind {
    Printer,
    Process,
    Filament,
}

/// One profile file.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Profile {
    #[serde(rename = "type")]
    pub kind: ProfileKind,
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub vendor: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub compatible_printers: Option<Vec<String>>,
    /// The id of the process a printer starts with.
    #[serde(default)]
    pub default_process: Option<String>,
    /// The id of the filament a printer starts with.
    #[serde(default)]
    pub default_filament: Option<String>,
    #[serde(default)]
    pub settings: BTreeMap<String, String>,
}

impl Profile {
    /// Reads one profile file.
    pub fn read(path: &Path) -> Result<Profile, String> {
        let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
        serde_json::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))
    }
}

/// Every profile in a folder.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Catalog {
    pub profiles: Vec<Profile>,
    /// Files that were skipped, with why.
    pub warnings: Vec<String>,
}

impl Catalog {
    pub fn of(&self, kind: ProfileKind) -> impl Iterator<Item = &Profile> {
        self.profiles.iter().filter(move |p| p.kind == kind)
    }

    pub fn find(&self, kind: ProfileKind, id: &str) -> Option<&Profile> {
        self.of(kind).find(|p| p.id == id)
    }

    /// The profile `printer` starts with, if it names one that's here and meant for it.
    fn default_id<'a>(&self, printer: &Profile, kind: ProfileKind, id: Option<&'a str>) -> Option<&'a str> {
        let profile = self.find(kind, id?)?;
        let fits = profile.compatible_printers.as_ref().is_none_or(|ids| ids.contains(&printer.id));
        if fits { id } else { None }
    }

    /// The defaults that `to_json` leaves out, one message each.
    fn unusable_defaults(&self) -> Vec<String> {
        let mut messages = Vec::new();
        for printer in self.of(ProfileKind::Printer) {
            for (kind, id) in [(ProfileKind::Process, &printer.default_process), (ProfileKind::Filament, &printer.default_filament)] {
                if let Some(id) = id
                    && self.default_id(printer, kind, Some(id)).is_none()
                {
                    messages
                        .push(format!("{}: the default {kind:?} '{id}' isn't in the folder or isn't meant for this printer", printer.id));
                }
            }
        }
        messages
    }

    /// The ABI's catalog document.
    pub fn to_json(&self) -> String {
        let printers: Vec<_> = self
            .of(ProfileKind::Printer)
            .map(|p| {
                // Only what the profile itself says: a setting's default isn't its word.
                let number = |key: &str| p.settings.get(key).and_then(|v| v.parse::<f64>().ok());
                // The corners `place` puts objects between (engine.rs).
                let bed = number("bed_width").zip(number("bed_depth")).map(|(w, d)| [[0.0, 0.0], [w, 0.0], [w, d], [0.0, d]]);
                json!({
                    "id": p.id, "name": p.name, "vendor": p.vendor.clone().unwrap_or_default(), "model": p.model,
                    "nozzle_diameter": number("nozzle_diameter"),
                    "bed_outline": bed, "printable_height": number("max_print_height"),
                    "default_process": self.default_id(p, ProfileKind::Process, p.default_process.as_deref()),
                    "default_filament": self.default_id(p, ProfileKind::Filament, p.default_filament.as_deref()),
                })
            })
            .collect();
        let others = |kind| -> Vec<_> {
            self.of(kind)
                .map(|p| json!({"id": p.id, "name": p.name, "vendor": p.vendor, "compatible_printers": p.compatible_printers}))
                .collect()
        };
        json!({"printers": printers, "processes": others(ProfileKind::Process), "filaments": others(ProfileKind::Filament)}).to_string()
    }
}

/// Reads every `*.json` file in `folder` (not recursive), in file-name order.
pub fn load_folder(folder: &Path) -> Result<Catalog, String> {
    let entries = std::fs::read_dir(folder).map_err(|e| format!("{}: {e}", folder.display()))?;
    let mut paths: Vec<_> =
        entries.filter_map(|e| e.ok().map(|e| e.path())).filter(|p| p.is_file() && p.extension().is_some_and(|x| x == "json")).collect();
    paths.sort();
    let mut catalog = Catalog::default();
    for path in paths {
        match Profile::read(&path) {
            Ok(profile) => {
                if catalog.profiles.iter().any(|p| p.kind == profile.kind && p.id == profile.id) {
                    return Err(format!("{}: duplicate {:?} id '{}'", path.display(), profile.kind, profile.id));
                }
                catalog.profiles.push(profile);
            }
            Err(message) => catalog.warnings.push(message),
        }
    }
    let unusable = catalog.unusable_defaults();
    catalog.warnings.extend(unusable);
    Ok(catalog)
}

/// A printer, a process, filaments, and overrides (the ABI's profile selection).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Selection {
    pub printer: String,
    pub process: String,
    pub filaments: Vec<String>,
    #[serde(default)]
    pub overrides: BTreeMap<String, String>,
}

/// Applies `settings` on top of `config`, refusing unknown keys.
pub fn apply(config: &mut BTreeMap<String, String>, settings: &BTreeMap<String, String>, origin: &str) -> Result<(), String> {
    for (key, value) in settings {
        if settings::find(key).is_none() {
            return Err(format!("{origin}: unknown setting '{key}'"));
        }
        config.insert(key.clone(), value.clone());
    }
    Ok(())
}

/// Defaults, then the printer, the process, the filament and the overrides.
pub fn resolve(catalog: &Catalog, selection: &Selection) -> Result<BTreeMap<String, String>, String> {
    if selection.filaments.len() > 1 {
        return Err("one filament only: multi-material isn't supported yet".into());
    }
    let mut config = settings::defaults();
    let printer = catalog.find(ProfileKind::Printer, &selection.printer).ok_or_else(|| format!("no printer '{}'", selection.printer))?;
    apply(&mut config, &printer.settings, &printer.id)?;
    let process = catalog.find(ProfileKind::Process, &selection.process).ok_or_else(|| format!("no process '{}'", selection.process))?;
    apply(&mut config, &process.settings, &process.id)?;
    for id in &selection.filaments {
        let filament = catalog.find(ProfileKind::Filament, id).ok_or_else(|| format!("no filament '{id}'"))?;
        apply(&mut config, &filament.settings, &filament.id)?;
    }
    apply(&mut config, &selection.overrides, "overrides")?;
    Ok(config)
}

/// Lowercase hex SHA-256 of a configuration's canonical JSON (keys sorted).
pub fn config_sha256(config: &BTreeMap<String, String>) -> String {
    let canonical = serde_json::to_string(config).expect("a string map always serialises");
    sha256_hex(canonical.as_bytes())
}

/// Lowercase hex SHA-256 of `bytes`.
pub fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().fold(String::with_capacity(64), |mut hex, b| {
        let _ = write!(hex, "{b:02x}");
        hex
    })
}
