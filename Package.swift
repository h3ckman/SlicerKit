// swift-tools-version: 6.1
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

// GCodeKitUI's wgpu renderer: ViewportKit's renderer and its G-code layer (forge D-55, D-56).
// Normally ViewportKit's ViewportKitRender product, at the release viewportkit.lock.json names,
// so an app that also draws with ViewportKit links one copy (ViewportKit VK-13). CI's parity
// runs build the commit the lock pins into build/ (scripts/build-viewportkit-render.sh), which
// then links instead. Without either, GCodeKitUI draws with Metal only.
func wgpuRenderer() -> (packages: [Package.Dependency], dependencies: [Target.Dependency], targets: [Target],
                        linker: [LinkerSetting]) {
    #if canImport(Darwin)
    let name = "ViewportKitRenderFFI"
    let apple = TargetDependencyCondition.when(platforms: [.iOS, .macOS])
    if FileManager.default.fileExists(atPath: Context.packageDirectory + "/build/\(name).xcframework") {
        // What the Rust static library needs from the system (rustc --print native-static-libs).
        let linker: [LinkerSetting] = ["Metal", "QuartzCore", "CoreGraphics", "Foundation"].map { .linkedFramework($0) }
            + [.linkedLibrary("objc"), .linkedLibrary("iconv")]
        return ([], [.target(name: name, condition: apple)], [.binaryTarget(name: name, path: "build/\(name).xcframework")], linker)
    }
    guard let data = FileManager.default.contents(atPath: Context.packageDirectory + "/viewportkit.lock.json"),
          let lock = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let repository = lock["repository"] as? String,
          let release = (lock["binary"] as? [String: Any])?["release"] as? String,
          let version = Version(release) else { return ([], [], [], []) }
    return ([.package(url: repository, .upToNextMinor(from: version))],
            [.product(name: "ViewportKitRender", package: "ViewportKit", condition: apple)], [], [])
    #else
    return ([], [], [], [])
    #endif
}

// GCodeKitUI: the SwiftUI preview and its Metal and wgpu renderers, on Apple platforms
// only, so the portable targets still build on Linux (SK-25).
func appleUI(_ wgpu: (packages: [Package.Dependency], dependencies: [Target.Dependency], targets: [Target],
                        linker: [LinkerSetting])) -> (products: [Product], targets: [Target]) {
    #if canImport(Darwin)
    return (
        [.library(name: "GCodeKitUI", targets: ["GCodeKitUI"])],
        [
            .target(name: "GCodeKitUI", dependencies: ["GCodeKit"] + wgpu.dependencies, resources: [.process("Resources")],
                    linkerSettings: wgpu.linker),
            .testTarget(name: "GCodeKitUITests", dependencies: ["GCodeKitUI", "GCodeKit"] + wgpu.dependencies),
        ] + wgpu.targets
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
    ] + ui.products + orca.products,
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
    ] + ui.targets + orca.targets,
    cLanguageStandard: .c11
)
