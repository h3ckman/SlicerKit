// swift-tools-version: 6.1
// SPDX-License-Identifier: MPL-2.0
//
// SlicerKit: the engine-neutral core (SlicerKit, SlicerKitABI, GCodeKit), MPL-2.0.
// Engine products (SlicerKitOrca, SlicerKitPrusa) are AGPL-3.0 and live in engines/<id>/;
// they join this manifest when their binaries exist (localEngine below).
import Foundation
import PackageDescription

// Engine products join the manifest when their binary is built locally
// (engines/<id>/scripts/build-core.sh) and their bundled profiles are exported
// (scripts/export-profiles.sh). Release assets replace the local check in M1
// (design.md › Package manifest). The binaries have iOS slices only so far, so the
// engine links on iOS; elsewhere its adapter builds and reports the engine unavailable.
func localEngine(_ folder: String, binary: String, product: String) -> (products: [Product], targets: [Target]) {
    let root = Context.packageDirectory + "/" + folder
    guard FileManager.default.fileExists(atPath: "\(root)/build/\(binary).xcframework"),
          FileManager.default.fileExists(atPath: "\(root)/Sources/\(product)/OrcaResources") else {
        return ([], [])
    }
    let ios = TargetDependencyCondition.when(platforms: [.iOS])
    return (
        [.library(name: product, targets: [product])],
        [
            .binaryTarget(name: binary, path: "\(folder)/build/\(binary).xcframework"),
            .target(
                name: product,
                dependencies: ["SlicerKit", .target(name: binary, condition: ios)],
                path: "\(folder)/Sources/\(product)",
                resources: [.copy("OrcaResources")],
                linkerSettings: [
                    // What libslic3r and its dependencies need from the system (orca-build-notes.md).
                    .linkedLibrary("c++", .when(platforms: [.iOS])),
                    .linkedLibrary("iconv", .when(platforms: [.iOS])),
                    .linkedFramework("CoreFoundation", .when(platforms: [.iOS])),
                    .linkedFramework("ModelIO", .when(platforms: [.iOS])),
                ]
            ),
            .testTarget(name: "\(product)Tests", dependencies: [.target(name: product), "SlicerKit", "GCodeKit"],
                        path: "\(folder)/Tests/\(product)Tests"),
        ]
    )
}

let orca = localEngine("engines/orca", binary: "OrcaEngineCore", product: "SlicerKitOrca")

let package = Package(
    name: "SlicerKit",
    platforms: [.iOS(.v17), .macOS(.v14)],  // engines/orca/engine.lock.json › toolchain.deployment_target
    products: [
        .library(name: "SlicerKit", targets: ["SlicerKit"]),
        .library(name: "SlicerKitABI", targets: ["SlicerKitABI"]),  // for engine authors
        .library(name: "GCodeKit", targets: ["GCodeKit"]),
        // TODO(M1): GCodeKitUI (SwiftUI preview) and SlicerKitConformance (the kit every engine runs).
    ] + orca.products,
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

        // Engine products (SlicerKitOrca now, SlicerKitPrusa in M2) come from localEngine above.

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
    ] + orca.targets,
    cLanguageStandard: .c11
)
