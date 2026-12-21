# Third-party code in our own engine

Our engine (`engines/native`) is written from scratch for SlicerKit (AGPL-3.0-only, or a commercial
licence from the Forge project: see [`LICENSE`](LICENSE) and [`README.md`](README.md)). It contains
no code from OrcaSlicer, PrusaSlicer, Bambu Studio, CuraEngine or Slic3r.

It links these crates. Every one is under a permissive licence (no copyleft), so both the AGPL and
the commercial licence stay possible; each was checked against Forge D-23 when it was added. Binary
distributions must carry their licence texts (a packaging step, generated from `cargo metadata`).

| Crate | Version | Licence | Used for |
|---|---|---|---|
| [`i_overlay`](https://github.com/iShape-Rust/iOverlay), `i_float`, `i_shape`, `i_tree`, `i_key_sort`, `libm` | 9.4.0, 5.0.0, 5.0.0, 0.20.0, 0.12.0, 0.2.16 | MIT (`i_overlay`: MIT OR Apache-2.0) | Polygon booleans and offsets (walls, cross-section clean-up) |
| [`rayon`](https://github.com/rayon-rs/rayon), `rayon-core`, `crossbeam-deque`, `crossbeam-epoch`, `crossbeam-utils`, `either` | 1.12.0, 1.13.0, 0.8.8, 0.9.21, 0.8.23, 1.19.0 | MIT OR Apache-2.0 | Slicing layers in parallel |
| [`serde`](https://github.com/serde-rs/serde), `serde_core`, `serde_derive`, [`serde_json`](https://github.com/serde-rs/json), `itoa`, `zmij`, `memchr` | 1.0.230, 1.0.157, 1.0.19, 1.0.23, 2.8.4 | MIT OR Apache-2.0 (`zmij`: MIT; `memchr`: Unlicense OR MIT) | The ABI's JSON documents, profiles, benchmark results |
| [`sha2`](https://github.com/RustCrypto/hashes), `digest`, `block-buffer`, `crypto-common`, `hybrid-array`, `const-oid`, `typenum`, `cpufeatures` | 0.11.3, 0.11.3, 0.12.3, 0.2.2, 0.4.16, 0.10.3, 1.20.1, 0.3.2 | MIT OR Apache-2.0 | SHA-256 of resolved settings and models |
| [`libc`](https://github.com/rust-lang/libc), `cfg-if` | 0.2.192, 1.0.5 | MIT OR Apache-2.0 | Peak memory and device facts in the CLI's benchmarks; CPU feature detection for SHA-256 |

Build-time only (procedural macros, not in the binary): `proc-macro2`, `quote`, `syn` (MIT OR
Apache-2.0), `unicode-ident` ((MIT OR Apache-2.0) AND Unicode-3.0).

Tests only: `proptest` and its dependencies, `tempfile` (MIT OR Apache-2.0). Fuzzing only:
`libfuzzer-sys` (MIT OR Apache-2.0, with LLVM's libFuzzer under Apache-2.0 WITH LLVM-exception).

**Algorithms:** each comes from published papers, documentation and observed behaviour, with its
sources in [`docs/`](docs/README.md).
