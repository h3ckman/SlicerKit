// SPDX-License-Identifier: MPL-2.0
//! The WGSL validates and translates for every backend without a GPU: Metal (MSL) for Apple
//! devices and SPIR-V for Vulkan on Android. WebGPU takes the WGSL itself.

use naga::back::{msl, spv};
use naga::valid::{Capabilities, ValidationFlags, Validator};

fn module() -> (naga::Module, naga::valid::ModuleInfo) {
    let module = naga::front::wgsl::parse_str(sk_gcode_render::SHADER_SOURCE).unwrap_or_else(|e| {
        panic!("{}", e.emit_to_string(sk_gcode_render::SHADER_SOURCE));
    });
    let info = Validator::new(ValidationFlags::all(), Capabilities::empty())
        .validate(&module)
        .unwrap_or_else(|e| panic!("{}", e.emit_to_string(sk_gcode_render::SHADER_SOURCE)));
    (module, info)
}

#[test]
fn every_entry_point_is_there() {
    let (module, _) = module();
    let mut names: Vec<_> = module.entry_points.iter().map(|e| e.name.as_str()).collect();
    names.sort_unstable();
    assert_eq!(names, ["bead_vertex", "grid_vertex", "line_fragment", "marker_vertex", "shaded_fragment", "travel_vertex"]);
}

#[test]
fn uniform_blocks_have_the_sizes_the_rust_side_uploads() {
    let (module, _) = module();
    let size = |name: &str| {
        let ty = module.types.iter().find(|(_, t)| t.name.as_deref() == Some(name)).unwrap_or_else(|| panic!("{name}")).1;
        ty.inner.size(module.to_ctx())
    };
    assert_eq!(size("Frame"), 144);
    assert_eq!(size("Palette"), 4752);
    assert_eq!(size("Segment"), 16);
}

#[test]
fn translates_to_metal() {
    let (module, info) = module();
    let options = msl::Options { lang_version: (2, 4), ..Default::default() };
    let pipeline = msl::PipelineOptions::default();
    let (source, _) = msl::write_string(&module, &info, &options, &pipeline).expect("MSL");
    assert!(source.contains("bead_vertex"));
}

#[test]
fn translates_to_spirv() {
    let (module, info) = module();
    let words = spv::write_vec(&module, &info, &spv::Options::default(), None).expect("SPIR-V");
    assert_eq!(words[0], 0x0723_0203, "SPIR-V magic number");
}
