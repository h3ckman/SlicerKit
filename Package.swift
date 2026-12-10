// swift-tools-version: 6.1
// SPDX-License-Identifier: MPL-2.0
//
// SlicerKit: the engine-neutral core (SlicerKit, SlicerKitABI, GCodeKit), MPL-2.0.
// Engine products (SlicerKitOrca, SlicerKitPrusa) are AGPL-3.0 and live in engines/<id>/;
// they join this manifest once their binaries exist (see the comment in `targets`).
import PackageDescription

let package = Package(
    name: "SlicerKit",
    platforms: [.iOS(.v17), .macOS(.v14)],  // engines/orca/engine.lock.json › toolchain.deployment_target
    products: [
        .library(name: "SlicerKit", targets: ["SlicerKit"]),
        .library(name: "SlicerKitABI", targets: ["SlicerKitABI"]),  // for engine authors
        .library(name: "GCodeKit", targets: ["GCodeKit"]),
        // TODO(M1): GCodeKitUI (SwiftUI preview) and SlicerKitConformance (the kit every engine runs).
    ],
    targets: [
        // The engine ABI. abi/sk_engine.h is the canonical header (engines vendor abi/ as is);
        // abi/ itself is the target folder and its public-header folder, so nothing is copied.
        // sk_engine_check.c exists because SwiftPM can't archive a header-only C target.
        .target(
            name: "SlicerKitABI",
            path: "abi",
            exclude: ["schemas"],
            sources: ["sk_engine_check.c"],
            publicHeadersPath: "."
        ),
        // G-code parsing; portable and usable without SlicerKit (Foundation only).
        .target(name: "GCodeKit"),
        // The Swift API. Talks to native engines through SlicerKitABI (internal import).
        .target(name: "SlicerKit", dependencies: ["SlicerKitABI", "GCodeKit"]),

        // Engine products go here, once their binaries exist (design.md › Package manifest):
        //   engineCore("OrcaEngineCore", folder: "engines/orca", release: ..., checksum: ...),
        //   .target(name: "SlicerKitOrca", dependencies: ["SlicerKit", "OrcaEngineCore"],
        //           path: "engines/orca/Sources/SlicerKitOrca", resources: [.copy("Profiles")]),
        //   .testTarget(name: "SlicerKitOrcaTests", ..., path: "engines/orca/Tests"),
        // and SlicerKitPrusa the same way from engines/prusa (M2).

        // A tiny MPL-2.0 C engine with deterministic fake G-code, for tests (not a product).
        .target(
            name: "SKTestEngine",
            dependencies: ["SlicerKitABI"],
            path: "Tests/TestEngine",
            linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))]
        ),
        .testTarget(name: "SlicerKitTests", dependencies: ["SlicerKit", "SKTestEngine"]),
        .testTarget(name: "SlicerKitABITests", dependencies: ["SlicerKit", "SlicerKitABI", "SKTestEngine"]),
        .testTarget(name: "GCodeKitTests", dependencies: ["GCodeKit"]),
    ],
    cLanguageStandard: .c11
)
