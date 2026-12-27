// swift-tools-version: 6.4
// SPDX-License-Identifier: MPL-2.0
//
// SlicerKit: the engine-neutral core (SlicerKit, SlicerKitABI, GCodeKit), MPL-2.0.
// Engine products (SlicerKitOrca, SlicerKitPrusa) are AGPL-3.0 and live in engines/<id>/;
// they join this manifest when their binaries exist (engine(_:binary:product:) below).
import Foundation
import PackageDescription

// Engine products. An engine's binary is its locally built XCFramework when one exists
// (engines/<id>/scripts/build-engine.sh), otherwise the published release its
// engine.lock.json names (binary.url and binary.checksum), so the lock file is the one
// place that says which binary SlicerKit ships. Without either, the product is left out
// and the package still resolves. Binaries are Apple-only (Linux skips them), for the platforms
// given: elsewhere the adapter builds and reports the engine unavailable.
func engine(_ folder: String, binary: String, product: String,
            platforms: [Platform]) -> (products: [Product], targets: [Target]) {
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
    var resources: [Resource] = [.process("Resources")]
    if FileManager.default.fileExists(atPath: "\(root)/Sources/\(product)/Licenses") {
        resources.append(.copy("Licenses"))  // the license texts the binary's framework lacks
    }
    return (
        [.library(name: product, targets: [product])],
        [
            binaryTarget,
            .target(
                name: product,
                dependencies: ["SlicerKit", .target(name: binary, condition: .when(platforms: platforms))],
                path: "\(folder)/Sources/\(product)",
                resources: resources
            ),
            .testTarget(name: "\(product)Tests", dependencies: [.target(name: product), "SlicerKit", "GCodeKit", "SlicerKitConformance"],
                        path: "\(folder)/Tests/\(product)Tests"),
        ]
    )
    #else
    return ([], [])
    #endif
}

let orca = engine("engines/orca", binary: "OrcaEngineCore", product: "SlicerKitOrca", platforms: [.iOS])
let prusa = engine("engines/prusa", binary: "PrusaEngineCore", product: "SlicerKitPrusa", platforms: [.iOS, .macOS])
// What an app with two slicers does, where both are there.
let together: [Target] = orca.products.isEmpty || prusa.products.isEmpty ? [] : [
    .testTarget(name: "EnginesTogetherTests", dependencies: ["SlicerKitOrca", "SlicerKitPrusa", "SlicerKit", "GCodeKit"],
                path: "engines/Tests/EnginesTogetherTests"),
]

// GCodeKitUI's wgpu renderer: Sampo3D's renderer and its G-code layer (forge D-55, D-56), its
// Sampo3DRender product, which carries the Sampo3DFFI binary and its C module Sampo3DRenderFFI.
// It's an ordinary dependency, so an app that also draws with Sampo3D links one copy (Sampo3D
// VK-13). CI's parity runs build that release's renderer from source and point the dependency
// at it (scripts/build-sampo3d-render.sh, `swift package edit`). Apple platforms only.
func wgpuRenderer() -> (packages: [Package.Dependency], dependencies: [Target.Dependency]) {
    #if canImport(Darwin)
    return ([.package(url: "https://github.com/h3ckman/sampo-3d", exact: "0.11.0")],
            [.product(name: "Sampo3DRender", package: "sampo-3d", condition: .when(platforms: [.iOS, .macOS]))])
    #else
    return ([], [])
    #endif
}

// GCodeKitUI: the SwiftUI preview and its Metal and wgpu renderers, on Apple platforms
// only, so the portable targets still build on Linux (SK-25).
func appleUI(_ wgpu: (packages: [Package.Dependency], dependencies: [Target.Dependency])) -> (products: [Product], targets: [Target]) {
    #if canImport(Darwin)
    return (
        [.library(name: "GCodeKitUI", targets: ["GCodeKitUI"])],
        [
            .target(name: "GCodeKitUI", dependencies: ["GCodeKit"] + wgpu.dependencies, resources: [.process("Resources")]),
            .testTarget(name: "GCodeKitUITests", dependencies: ["GCodeKitUI", "GCodeKit"] + wgpu.dependencies),
        ]
    )
    #else
    return ([], [])
    #endif
}

let wgpu = wgpuRenderer()
let ui = appleUI(wgpu)
let packages: [Package.Dependency] = wgpu.packages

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
        .library(name: "SlicerKitConformance", targets: ["SlicerKitConformance"]),  // for engine test targets
    ] + ui.products + orca.products + prusa.products,
    dependencies: packages,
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
        // The string catalog and privacy manifest are Apple resources; Linux uses the
        // English text built into the code (Localization.swift).
        .target(name: "SlicerKit", dependencies: ["SlicerKitABI", "GCodeKit"],
                exclude: appleResources ? [] : ["Resources"],
                resources: appleResources ? [.process("Resources")] : []),

        // The conformance kit every engine's tests run (docs/engines.md). It carries the
        // ABI's JSON Schemas in code (scripts/embed-abi-schemas.py), so it needs no resources.
        .target(name: "SlicerKitConformance", dependencies: ["SlicerKit", "SlicerKitABI", "GCodeKit"]),
        // Writes the fixtures as STL files for tools outside Swift (not a product).
        .executableTarget(name: "conformance-fixtures", dependencies: ["SlicerKitConformance"]),

        // Engine products (SlicerKitOrca, SlicerKitPrusa) come from engine(_:binary:product:) above.

        // A tiny MPL-2.0 C engine with deterministic fake G-code, for tests (not a product).
        .target(
            name: "SKTestEngine",
            dependencies: ["SlicerKitABI"],
            path: "Tests/TestEngine",
            linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))]
        ),
        .testTarget(name: "SlicerKitTests", dependencies: ["SlicerKit", "SlicerKitABI", "SKTestEngine"]),
        .testTarget(name: "SlicerKitABITests",
                    dependencies: ["SlicerKit", "SlicerKitABI", "SKTestEngine", "SlicerKitConformance"]),
        .testTarget(name: "SlicerKitConformanceTests", dependencies: ["SlicerKitConformance", "SlicerKit", "SKTestEngine"]),
        .testTarget(name: "GCodeKitTests", dependencies: ["GCodeKit"]),
    ] + ui.targets + orca.targets + prusa.targets + together,
    cLanguageStandard: .c11
)
