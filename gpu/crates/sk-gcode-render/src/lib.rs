// SPDX-License-Identifier: MPL-2.0
//! SlicerKit's G-code preview renderer on wgpu (forge D-53).
//!
//! It draws what GCodeKitUI's Metal renderer draws (SlicerKit SK-31), from the same data:
//! GCodeKit's move buffer, 28 bytes a move (a 12-byte end point and a 16-byte [`Segment`]),
//! uploaded once. Each move is one instance of a 10-vertex bead expanded in the vertex stage;
//! scrubbing changes only the first move and the instance count, and recolouring one uniform.
//!
//! - [`Context`]: the device and the pipelines, shared by every view.
//! - [`Scene`]: one document's buffers.
//! - [`Target`]: where frames go: a window surface (a `CAMetalLayer`, an `ANativeWindow`, a
//!   `<canvas>`) or an offscreen texture that can be read back.
//!
//! The C ABI (`include/sk_gcode_render.h`) wraps these for Swift and Kotlin; `web` wraps them
//! for JavaScript.

pub mod bounds;
mod gpu;
mod math;

pub use gpu::{Context, Error, FrameInput, Palette, Scene, Segment, Target};
pub use math::Mat4;

#[cfg(not(target_arch = "wasm32"))]
pub mod ffi;

#[cfg(target_arch = "wasm32")]
pub mod web;

/// The WGSL source of every pipeline.
pub const SHADER_SOURCE: &str = include_str!("../shaders/gcode.wgsl");

/// What a colouring mode is called in `FrameInput::coloring` (the order of GCodeKitUI's
/// `GCodePreview.Coloring`).
pub mod coloring {
    pub const FEATURE: u32 = 0;
    pub const SPEED: u32 = 1;
    pub const FAN: u32 = 2;
    pub const HEIGHT: u32 = 3;
    pub const WIDTH: u32 = 4;
    pub const FLOW: u32 = 5;
    pub const TOOL: u32 = 6;
}

/// Move kinds in `Segment::info` bits 0–7 (GCodeKit's `Toolpath` kinds).
pub mod kind {
    pub const TRAVEL: u8 = 0;
    pub const EXTRUSION: u8 = 1;
}
