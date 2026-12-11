// SPDX-License-Identifier: AGPL-3.0-only
//! Our own slicing engine: STL → layers → walls → G-code, built for phones (bounded memory,
//! parallel by layer, streaming output).
//!
//! Every stage has a spec in words in `engines/native/docs/`, written before its code.
//!
//! ```no_run
//! use sk_native::{engine, fixtures, settings};
//! let settings = settings::Settings::from_map(&settings::defaults()).unwrap();
//! let job = engine::Job {
//!     objects: vec![engine::Object { name: "cube".into(), mesh: fixtures::cube(20.0) }],
//!     settings,
//!     center: true,
//! };
//! let mut gcode = Vec::new();
//! let summary = engine::slice(&job, &mut gcode, &engine::Hooks::default()).unwrap();
//! println!("{} layers, {:.0} s", summary.layers, summary.duration_s);
//! ```

pub mod engine;
pub mod fill;
pub mod fixtures;
pub mod gcode;
pub mod geom;
pub mod layers;
pub mod mesh;
pub mod plan;
pub mod profiles;
pub mod settings;
pub mod slice;
pub mod stl;
pub mod walls;

/// The engine's version (the workspace version).
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
/// The engine's id in SlicerKit (`info_json`'s `id`).
pub const ENGINE_ID: &str = "native";
/// The engine's display name.
pub const ENGINE_NAME: &str = "SlicerKit Native";
