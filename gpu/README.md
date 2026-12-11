# GPU work shared across platforms

GPU code that every platform needs, written once in Rust on [wgpu](https://wgpu.rs) with WGSL
shaders: Metal on iPhone, iPad and Mac, Vulkan on Android, WebGPU in browsers (forge D-53).
MPL-2.0, like SlicerKit's core; third-party crates in [`NOTICE.md`](NOTICE.md).

**`sk-gcode-render`**, the G-code preview's renderer: what GCodeKitUI's Metal renderer draws
(SK-31), from the same 28 bytes a move, on every platform. One instanced bead per move,
expanded in the vertex stage; scrubbing changes the first move and the instance count,
recolouring one uniform. It owns its drawing surface and takes the camera's view and projection
matrices each frame. Details and parity: `docs/decisions.md` › SK-32.

| | Surface | Binding | Package |
|---|---|---|---|
| Apple | a `CAMetalLayer` | C ABI ([`sk_gcode_render.h`](crates/sk-gcode-render/include/sk_gcode_render.h)), wrapped by GCodeKitUI | `SKGCodeRender.xcframework` (static) |
| Android | an `ANativeWindow` from a `SurfaceView` | the same C ABI, through JNI | `libsk_gcode_render.so` per ABI |
| Web | a `<canvas>` | wasm-bindgen (`GCodeRenderer`) | wasm and JS glue |

## Commands
- Tests (offscreen frames need a GPU; they pass with a note without one, or fail with
  `SKGR_REQUIRE_GPU=1`): `cargo test --workspace`
- The C ABI against the header: `scripts/abi-smoke.sh`
- The XCFramework for GCodeKitUI: `scripts/build-xcframework.sh` (all slices; needs rustup's
  Apple targets), or `--slice macos --macos-archs aarch64` with Homebrew's Rust. Package.swift
  uses `build/SKGCodeRender.xcframework` when it exists; delete it to go back to Metal only.
- Android and the web: the steps in `.github/workflows/gpu.yml` (cargo-ndk, wasm-bindgen);
  `web/index.html` draws a test print in a WebGPU browser.

The toolchain is Rust 1.85.1, shared with `engines/native`; wgpu is pinned at 26.0.1, the last
release that builds on it (27 needs 1.88).
