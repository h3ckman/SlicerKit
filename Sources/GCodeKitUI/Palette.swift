// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import SwiftUI

extension GCodePreview {
    /// What the colors of the toolpath show.
    public enum Coloring: String, CaseIterable, Hashable, Sendable, Codable {
        /// Each line type in its own color (outer wall, infill, support, …).
        case feature
        /// Print speed, slow to fast.
        case speed
        /// Part-cooling fan, off to full.
        case fanSpeed
        /// Layer height of each line.
        case layerHeight
        /// Width of each line.
        case lineWidth
        /// Plastic per second (line cross-section × speed), in mm³/s.
        case volumetricFlow
        /// Each tool (extruder) in its filament's color.
        case tool

        /// A short name for menus and legends.
        public var localizedName: String {
            switch self {
            case .feature: String(localized: "Line Type", bundle: .module, comment: "G-code preview coloring")
            case .speed: String(localized: "Speed", bundle: .module, comment: "G-code preview coloring")
            case .fanSpeed: String(localized: "Fan Speed", bundle: .module, comment: "G-code preview coloring")
            case .layerHeight: String(localized: "Layer Height", bundle: .module, comment: "G-code preview coloring")
            case .lineWidth: String(localized: "Line Width", bundle: .module, comment: "G-code preview coloring")
            case .volumetricFlow: String(localized: "Volumetric Flow", bundle: .module, comment: "G-code preview coloring")
            case .tool: String(localized: "Tool", bundle: .module, comment: "G-code preview coloring")
            }
        }
    }

    /// What the preview shows besides the extrusions, and how it colors them.
    public struct Options: Hashable, Sendable {
        /// What the colors show.
        public var coloring: Coloring
        /// Whether moves without extrusion are drawn as thin lines.
        public var showsTravelMoves: Bool
        /// Line types left out of the drawing.
        public var hiddenFeatures: Set<GCodeDocument.Feature>

        public init(coloring: Coloring = .feature, showsTravelMoves: Bool = false,
                    hiddenFeatures: Set<GCodeDocument.Feature> = []) {
            self.coloring = coloring
            self.showsTravelMoves = showsTravelMoves
            self.hiddenFeatures = hiddenFeatures
        }
    }

    /// The colors a preview draws with.
    ///
    /// The standard palette keeps the color families desktop slicers share (outer walls
    /// orange, inner walls yellow, infill dark red, support green, travel blue, …). Apps set
    /// their own, for example from design tokens, with ``SwiftUICore/View/gcodePreviewPalette(_:)``.
    public struct Palette: Sendable {
        /// Colors by line type; types not listed use ``otherFeature``.
        public var features: [GCodeDocument.Feature: Color]
        /// Line types without a color of their own.
        public var otherFeature: Color
        /// Travel moves.
        public var travel: Color
        /// Low to high, for speed, fan, height, width, and flow.
        public var gradient: [Color]
        /// Tool colors when the file doesn't name its filament colors.
        public var tools: [Color]
        /// The marker at the current move.
        public var toolMarker: Color
        /// The bed grid.
        public var bed: Color
        /// Behind everything; `nil` follows the system background.
        public var background: Color?

        public init(features: [GCodeDocument.Feature: Color], otherFeature: Color, travel: Color, gradient: [Color],
                    tools: [Color], toolMarker: Color, bed: Color, background: Color? = nil) {
            self.features = features
            self.otherFeature = otherFeature
            self.travel = travel
            self.gradient = gradient
            self.tools = tools
            self.toolMarker = toolMarker
            self.bed = bed
            self.background = background
        }

        /// The color for a line type.
        public subscript(feature: GCodeDocument.Feature) -> Color {
            features[feature] ?? otherFeature
        }

        /// SlicerKit's palette.
        public static let standard = Palette(
            features: [
                .outerWall: Color(hex: 0xFF8A1F),
                .innerWall: Color(hex: 0xF2C318),
                .overhangWall: Color(hex: 0x2F7FE0),
                .sparseInfill: Color(hex: 0xA3283C),
                .solidInfill: Color(hex: 0x9440CC),
                .topSurface: Color(hex: 0xE8344E),
                .bottomSurface: Color(hex: 0x6B5BD8),
                .bridge: Color(hex: 0x5A8DB8),
                .internalBridge: Color(hex: 0x82AACB),
                .gapFill: Color(hex: 0xF0F0F0),
                .ironing: Color(hex: 0xF08A7E),
                .skirt: Color(hex: 0x28A69F),
                .brim: Color(hex: 0x1E8A84),
                .support: Color(hex: 0x3EC43E),
                .supportInterface: Color(hex: 0x1F7A30),
                .supportTransition: Color(hex: 0x62A862),
                .primeTower: Color(hex: 0xA9D6A3),
                .custom: Color(hex: 0x8E8E93),
            ],
            otherFeature: Color(hex: 0xB4B4B8),
            travel: Color(hex: 0x2E86FF),
            gradient: [Color(hex: 0x2B4BEB), Color(hex: 0x1FA6E0), Color(hex: 0x3EC43E), Color(hex: 0xF2C318),
                       Color(hex: 0xE8344E)],
            tools: [Color(hex: 0xFF8A1F), Color(hex: 0x2F7FE0), Color(hex: 0x3EC43E), Color(hex: 0xE8344E),
                    Color(hex: 0x9440CC), Color(hex: 0xF2C318), Color(hex: 0x28A69F), Color(hex: 0x8E8E93)],
            toolMarker: Color(white: 0.92),
            bed: Color.secondary
        )
    }
}

extension GCodeDocument.Feature {
    /// The line type's name for a legend, in the user's language. Unknown types show the
    /// slicer's own name.
    public var localizedName: String {
        switch self {
        case .outerWall: String(localized: "Outer wall", bundle: .module, comment: "G-code line type")
        case .innerWall: String(localized: "Inner wall", bundle: .module, comment: "G-code line type")
        case .overhangWall: String(localized: "Overhang wall", bundle: .module, comment: "G-code line type")
        case .sparseInfill: String(localized: "Sparse infill", bundle: .module, comment: "G-code line type")
        case .solidInfill: String(localized: "Solid infill", bundle: .module, comment: "G-code line type")
        case .topSurface: String(localized: "Top surface", bundle: .module, comment: "G-code line type")
        case .bottomSurface: String(localized: "Bottom surface", bundle: .module, comment: "G-code line type")
        case .bridge: String(localized: "Bridge", bundle: .module, comment: "G-code line type")
        case .internalBridge: String(localized: "Internal bridge", bundle: .module, comment: "G-code line type")
        case .gapFill: String(localized: "Gap fill", bundle: .module, comment: "G-code line type")
        case .ironing: String(localized: "Ironing", bundle: .module, comment: "G-code line type")
        case .skirt: String(localized: "Skirt", bundle: .module, comment: "G-code line type")
        case .brim: String(localized: "Brim", bundle: .module, comment: "G-code line type")
        case .support: String(localized: "Support", bundle: .module, comment: "G-code line type")
        case .supportInterface: String(localized: "Support interface", bundle: .module, comment: "G-code line type")
        case .supportTransition: String(localized: "Support transition", bundle: .module, comment: "G-code line type")
        case .primeTower: String(localized: "Prime tower", bundle: .module, comment: "G-code line type")
        case .custom: String(localized: "Custom G-code", bundle: .module, comment: "G-code line type")
        case .unknown: String(localized: "Other", bundle: .module, comment: "G-code line type the file doesn't name")
        default: rawValue
        }
    }
}

extension Color {
    /// An sRGB color from `0xRRGGBB`.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// `#RRGGBB` as slicers write filament colors.
    init?(slicerHex text: String) {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

// MARK: Environment

struct PaletteKey: EnvironmentKey {
    static let defaultValue = GCodePreview.Palette.standard
}

struct ControlsVisibilityKey: EnvironmentKey {
    static let defaultValue: Visibility = .automatic
}

extension EnvironmentValues {
    var gcodePreviewPalette: GCodePreview.Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }

    var gcodePreviewControls: Visibility {
        get { self[ControlsVisibilityKey.self] }
        set { self[ControlsVisibilityKey.self] = newValue }
    }
}

extension View {
    /// Sets the colors of G-code previews in this view, for example from an app's design tokens.
    public func gcodePreviewPalette(_ palette: GCodePreview.Palette) -> some View {
        environment(\.gcodePreviewPalette, palette)
    }

    /// Shows or hides the built-in controls of G-code previews in this view: the layer and
    /// move sliders, the legend, and the view menu. Hide them to put your own around the
    /// preview and drive it through its bindings.
    public func gcodePreviewControls(_ visibility: Visibility) -> some View {
        environment(\.gcodePreviewControls, visibility)
    }
}
