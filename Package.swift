// swift-tools-version: 6.1
// SPDX-License-Identifier: MPL-2.0
//
// SlicerKit: the engine-neutral core (SlicerKit, SlicerKitABI, GCodeKit, Viewport), MPL-2.0.
// Engine products (SlicerKitOrca, SlicerKitPrusa) are AGPL-3.0 and live in engines/<id>/;
// they join this manifest when their binaries exist (engine(_:binary:product:) below).
import Foundation
import PackageDescription

// Engine products. An engine's binary is its locally built XCFramework when one exists
// (engines/<id>/scripts/build-engine.sh), otherwise the published release its
// engine.lock.json names (binary.url and binary.checksum), so the lock file is the one
// place that says which binary SlicerKit ships. Without either, the product is left out
// and the package still resolves. Binaries are Apple-only (Linux skips them), with iOS
// slices so far: elsewhere the adapter builds and reports the engine unavailable.
func engine(_ folder: String, binary: String, product: String) -> (products: [Product], targets: [Target]) {
    #if canImport(Darwin)
    let root = Context.packageDirectory + "/" + folder
    let binaryTarget: Target
    if FileManager.default.fileExists(atPath: "\(root)/build/\(binary).xcframework") {
        binaryTarget = .binaryTarget(name: binary, path: "\(folder)/build/\(binary).xcframework")
    } else if let data = FileManager.default.contents(atPath: "\(root)/engine.lock.json"),
              let lock = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let release = lock["binary"] as? [String: Any],
              let url = release["url"] as? String, let checksum = release["checksum"] as? String {
        binaryTarget = .binaryTarget(name: binary, url: url, checksum: checksum)
    } else {
        return ([], [])
    }
    return (
        [.library(name: product, targets: [product])],
        [
            binaryTarget,
            .target(
                name: product,
                dependencies: ["SlicerKit", .target(name: binary, condition: .when(platforms: [.iOS]))],
                path: "\(folder)/Sources/\(product)"
            ),
            .testTarget(name: "\(product)Tests", dependencies: [.target(name: product), "SlicerKit", "GCodeKit", "SlicerKitConformance"],
                        path: "\(folder)/Tests/\(product)Tests"),
        ]
    )
    #else
    return ([], [])
    #endif
}

let orca = engine("engines/orca", binary: "OrcaEngineCore", product: "SlicerKitOrca")

// ViewportUI (the gesture layer's UIKit and AppKit views, SwiftUI overlays) and GCodeKitUI
// (the SwiftUI and Metal preview), on Apple platforms only, so the portable targets still
// build on Linux (SK-25).
func appleUI() -> (products: [Product], targets: [Target]) {
    #if canImport(Darwin)
    return (
        [
            .library(name: "ViewportUI", targets: ["ViewportUI"]),
            .library(name: "GCodeKitUI", targets: ["GCodeKitUI"]),
        ],
        [
            .target(name: "ViewportUI", dependencies: ["Viewport"], resources: [.process("Resources")]),
            .target(name: "GCodeKitUI", dependencies: ["GCodeKit", "Viewport", "ViewportUI"], resources: [.process("Resources")]),
            .testTarget(name: "GCodeKitUITests", dependencies: ["GCodeKitUI", "GCodeKit", "Viewport"]),
        ]
    )
    #else
    return ([], [])
    #endif
}

let ui = appleUI()

#if canImport(Darwin)
let appleResources = true
#else
let appleResources = false
#endif

let package = Package(
    name: "SlicerKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],  // engines/orca/engine.lock.json › toolchain.deployment_target
    products: [
        .library(name: "SlicerKit", targets: ["SlicerKit"]),
        .library(name: "SlicerKitABI", targets: ["SlicerKitABI"]),  // for engine authors
        .library(name: "GCodeKit", targets: ["GCodeKit"]),
        .library(name: "Viewport", targets: ["Viewport"]),  // one camera and gesture layer for 3D views
        .library(name: "SlicerKitConformance", targets: ["SlicerKitConformance"]),  // for engine test targets
    ] + ui.products + orca.products,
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
        // The shared 3D viewport's camera and gesture rules; portable (Foundation only), so
        // the rules are tested on Linux too. ViewportUI puts them on screen.
        .target(name: "Viewport"),
        // The Swift API. Talks to native engines through SlicerKitABI (internal import).
        // The string catalog and privacy manifest are Apple resources; Linux uses the
        // English text built into the code (Localization.swift).
        .target(name: "SlicerKit", dependencies: ["SlicerKitABI", "GCodeKit"],
                exclude: appleResources ? [] : ["Resources"],
                resources: appleResources ? [.process("Resources")] : []),

        // The conformance kit every engine's tests run (docs/engines.md). It carries the
        // ABI's JSON Schemas in code (scripts/embed-abi-schemas.py), so it needs no resources.
        .target(name: "SlicerKitConformance", dependencies: ["SlicerKit", "SlicerKitABI", "GCodeKit"]),

        // Engine products (SlicerKitOrca now, SlicerKitPrusa in M2) come from engine(_:binary:product:) above.

        // A tiny MPL-2.0 C engine with deterministic fake G-code, for tests (not a product).
        .target(
            name: "SKTestEngine",
            dependencies: ["SlicerKitABI"],
            path: "Tests/TestEngine",
            linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))]
        ),
        .testTarget(name: "SlicerKitTests", dependencies: ["SlicerKit", "SKTestEngine"]),
        .testTarget(name: "SlicerKitABITests",
                    dependencies: ["SlicerKit", "SlicerKitABI", "SKTestEngine", "SlicerKitConformance"]),
        .testTarget(name: "SlicerKitConformanceTests", dependencies: ["SlicerKitConformance", "SlicerKit", "SKTestEngine"]),
        .testTarget(name: "GCodeKitTests", dependencies: ["GCodeKit"]),
        .testTarget(name: "ViewportTests", dependencies: ["Viewport"]),
    ] + ui.targets + orca.targets,
    cLanguageStandard: .c11
)
