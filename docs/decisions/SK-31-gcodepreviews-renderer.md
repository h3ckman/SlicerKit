# SK-31 · GCodePreview's renderer

**Status:** **Superseded as the default by SK-32** (Alex, 2026-12-11); it stays as the fallback where wgpu is unavailable or refuses a scene · **Updated:** 2026-12-11

**Decision:** **GCodePreview's Metal renderer** (hand-written, not RealityKit's `LowLevelMesh`): moves go to the GPU once, 28 bytes each, and the vertex shader expands each into a bead

The task allowed two renderers, both measured in a time box ([#13](https://github.com/h3ckman/SlicerKit/issues/13)). SceneKit was ruled out from the start (soft-deprecated). The test plates repeat a 28 mm mini (OrcaSlicer 2.5.3, 0.20 mm, tree supports) on the bed, layer by layer. The sample's benchmark screen produced the numbers below (Release build, iPhone 18 Pro simulator on an M-series Mac).
- **Hand-written Metal:** GCodeKit already stores each move's end point as 12 packed bytes, which become the GPU's position buffer with one copy. A 16-byte record per move holds width, height, speed, line type, tool and fan. An instanced draw of a 10-vertex bead per move expands each move in the vertex shader: a diamond cross-section with normals pointing away from the axis, plus pointed ends that close corners. Moves that are hidden or don't extrude collapse to nothing.
  - Scrubbing layers or moves changes only the first move and the instance count.
  - Recoloring by speed, fan, height, width, flow or tool changes one uniform.
  - Travel moves are a second instanced line draw over the same buffers.
  - Requires iOS 17, the package's floor.
- **RealityKit `LowLevelMesh`:** no material can expand a bead from per-move data, so each move needs its own vertices: 10 vertices of 28 bytes and 48 32-bit indices, 472 bytes per move. Scrubbing works by changing the mesh part's index count. Recoloring means rewriting vertex colors, or a ShaderGraph lookup from a vertex attribute. Requires iOS 18.
- **Measured, 16 minis (1.28 M moves, 51 MB of G-code, parsed in 174 ms):**
  - Metal: first frame after 100 ms, 34 MB of GPU buffers.
  - LowLevelMesh: mesh built in 269 ms, **525 MB** of mesh buffers, all of it counted in the app's footprint.
  - Frame intervals while scrubbing a layer per frame: both 16.7 ms median, at the simulator's 60 Hz cap. Metal p95 19.1 ms, LowLevelMesh 17.3 ms.
- **Measured, 60 minis (4.79 M moves, 192 MB of G-code, parsed in 972 ms):**
  - Metal: first frame after 618 ms, 128 MB of GPU buffers.
  - Scrubbing: 18.3 ms median, 41 ms p95.
  - Orbiting with every layer showing: 38 ms median, which is vertex-bound.
  - LowLevelMesh: built in 1.1 s, **1.92 GB** of mesh buffers. Scrubbing: 18.1 ms median, 50 ms p95. A phone would end the app at that size (about 6 GB per app on iPhones, usually less).
- **Decision:** Metal. Memory decides it. On a phone, the app's limit binds before the GPU does (`../design/on-device.md`): a full plate at fine layers in RealityKit would take gigabytes, where Metal takes about 28 bytes per move. Metal also keeps scrubbing and recoloring free and stays on iOS 17. RealityKit wins on lighting and integration, which a toolpath preview barely uses. Forge's plate canvas stays in RealityKit (models, gizmos), with the same camera conventions.
- **Needs a real device:**
  - Frame time. The simulator renders with the Mac's GPU, caps at 60 Hz, and reports no GPU timestamps.
  - Thermal behaviour on long scrubs.
  - The memory limit with a 5-million-move plate on a 6 GB and an 8 GB iPhone.
  - Whether MSAA 4× stays affordable.
  - Run the benchmark screen on the floor device (iPhone 15 Pro) and an M-series iPad, then move this to Decided.
- **Not tried in the time box:** feeding beads to `LowLevelMesh` through per-instance vertex layouts (the 27 SDK's `Layout.stepFunction`). Unless a RealityKit material can place vertices from per-instance attributes, the beads would still be expanded per vertex.
