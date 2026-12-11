// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A G-code file the sample can show: the bundled example, one the person opened, or one
/// the sample sliced.
struct GCodeSource: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let url: URL
    /// Files from the Files app stay readable only while their security scope is open.
    let isSecurityScoped: Bool

    static let example = GCodeSource(
        name: String(localized: "28 mm Mini, OrcaSlicer 2.5.3"),
        url: Bundle.main.url(forResource: "Mini", withExtension: "gcode")!,
        isSecurityScoped: false)
}
