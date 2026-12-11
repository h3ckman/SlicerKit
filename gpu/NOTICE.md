# Third-party code in the GPU renderer

`gpu/` is written from scratch for SlicerKit under MPL-2.0 (the repository's [`LICENSE`](../LICENSE)).
It contains no code from OrcaSlicer, PrusaSlicer, Bambu Studio or any other slicer; the shaders
port GCodeKitUI's own Metal shaders (`Sources/GCodeKitUI/Shaders.swift`) to WGSL.

It links the crates below, pinned in [`Cargo.lock`](Cargo.lock). Every one is under a permissive
licence (no copyleft), checked against forge D-23 on 2026-12-11 with `cargo metadata` for each
target (Apple, Android, the web, Linux). Binary distributions must carry their licence texts.

| Crates | Licence | Where | Used for |
|---|---|---|---|
| [`wgpu`](https://github.com/gfx-rs/wgpu) 26.0.1, `wgpu-core` 26.0.1, `wgpu-hal` 26.0.6, `wgpu-types` 26.0.0, `naga` 26.0.0, `wgpu-core-deps-*` | MIT OR Apache-2.0 | all | The GPU API over Metal, Vulkan and WebGPU; WGSL compilation |
| `metal` 0.32, `objc` 0.2.7, `block` 0.1.6, `malloc_buf` 0.0.6, `core-foundation(-sys)`, `core-graphics-types`, `foreign-types*`, `paste` | MIT OR Apache-2.0 (`objc`, `block`, `malloc_buf`: MIT) | Apple | Metal bindings |
| `ash` 0.38, `gpu-alloc*`, `gpu-descriptor*`, `libloading` 0.8.9, `android_system_properties`, `renderdoc-sys` | MIT OR Apache-2.0 (`libloading`: ISC) | Android, Linux (and Apple, unused) | Vulkan bindings and memory |
| `wasm-bindgen` 0.2.130, `wasm-bindgen-futures`, `js-sys`, `web-sys` 0.3.107, `futures-*`, `slab`, `bumpalo`, `pin-project-lite` | MIT OR Apache-2.0 (`slab`: MIT) | Web | The JavaScript API and WebGPU bindings |
| `raw-window-handle` 0.6.2 | MIT OR Apache-2.0 OR Zlib | all | Surfaces on Android |
| `pollster` 0.4 | Apache-2.0 OR MIT | Apple, Android, Linux | Waiting on wgpu's futures |
| `spirv` 0.3, `codespan-reporting` 0.12 | Apache-2.0 | all | naga's SPIR-V output and its error messages |
| `bytemuck`, `foldhash` | Zlib OR Apache-2.0 OR MIT; Zlib | all | Inside wgpu |
| `hexf-parse` 0.2.1 | CC0-1.0 | all | naga's float literals |
| `termcolor` 1.4.1 | Unlicense OR MIT | all | naga's error messages |
| `zerocopy` 0.8 | BSD-2-Clause OR Apache-2.0 OR MIT | all | Inside the hash maps |
| `arrayvec`, `bit-set`, `bit-vec`, `bitflags`, `cfg-if`, `document-features`, `equivalent`, `half`, `hashbrown`, `indexmap`, `libc`, `litrs`, `lock_api`, `log`, `num-traits`, `once_cell`, `parking_lot(_core)`, `profiling`, `rustc-hash`, `scopeguard`, `serde(_core)`, `smallvec`, `static_assertions`, `thiserror`, `unicode-width` | MIT OR Apache-2.0 | all | Inside wgpu and naga |
| `libm` 0.2.16, `ordered-float` 5.0 | MIT | all | Inside wgpu and naga |

Build-time only (procedural macros and build scripts, not in the binary): `proc-macro2`, `quote`,
`syn`, `serde_derive`, `thiserror-impl`, `bytemuck_derive`, `wasm-bindgen-macro*`, `rustversion`,
`autocfg`, `cfg_aliases` (MIT OR Apache-2.0, `cfg_aliases`: MIT), `unicode-ident` ((MIT OR
Apache-2.0) AND Unicode-3.0).

Tests only: `naga` with its MSL and SPIR-V back ends (above). Fuzzing only (`fuzz/`):
`libfuzzer-sys` (MIT OR Apache-2.0, with LLVM's libFuzzer under Apache-2.0 WITH LLVM-exception). CI tools, not linked:
`cargo-ndk` 3.5.4 and `wasm-bindgen-cli` (MIT OR Apache-2.0).
