// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import SwiftUI

/// The built-in controls over the canvas, placed the way desktop slicers place them: the
/// legend top leading, the view menu top trailing, the layer slider on the trailing edge,
/// and the move slider along the bottom.
struct PreviewControls: View {
    let scene: PreviewScene
    @Binding var layers: ClosedRange<Int>
    @Binding var move: Int?
    @Binding var options: GCodePreview.Options
    let tools: [Color]
    let palette: GCodePreview.Palette
    let face: (GCodePreview.Camera.View) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let range = scene.clamp(layers)
        let compact = horizontalSizeClass == .compact || verticalSizeClass == .compact
        // Layered, so an open legend floats over the canvas instead of moving the sliders.
        ZStack {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                LayerRangeSlider(scene: scene, range: Binding(get: { range }, set: { layers = $0; move = nil }))
                    .frame(width: 96)
            }
            .padding(.top, 52)
            .padding(.bottom, 84)
            VStack {
                Spacer(minLength: 0)
                MoveSlider(scene: scene, layer: range.upperBound, move: $move)
                    .frame(maxWidth: 640)
            }
            // The whole height down to the move slider is offered to the legend, so a long
            // list can use it.
            HStack(alignment: .top, spacing: 8) {
                LegendView(scene: scene, options: $options, tools: tools, palette: palette,
                           startsCollapsed: compact)
                Spacer(minLength: 0)
                ViewMenu(face: face)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.bottom, 84)
        }
        .padding(compact ? 8 : 16)
    }
}

// MARK: Layer slider

/// A vertical slider with two thumbs for the range of visible layers.
struct LayerRangeSlider: View {
    let scene: PreviewScene
    @Binding var range: ClosedRange<Int>

    @State private var dragging: Thumb?

    private enum Thumb { case lower, upper }
    private let thumb: CGFloat = 26
    private let hit: CGFloat = 44

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let count = scene.layers.count
            let travel = max(height - hit, 1)
            let y: (Int) -> CGFloat = { index in
                hit / 2 + travel * (1 - CGFloat(index) / CGFloat(max(count - 1, 1)))
            }
            let layer: (CGFloat) -> Int = { location in
                let fraction = 1 - (location - hit / 2) / travel
                return min(max(Int((fraction * CGFloat(count - 1)).rounded()), 0), count - 1)
            }
            let x = geometry.size.width - hit / 2
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(width: 6, height: travel)
                    .position(x: x, y: height / 2)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: max(y(range.lowerBound) - y(range.upperBound), 6))
                    .position(x: x, y: (y(range.lowerBound) + y(range.upperBound)) / 2)

                thumbView(.lower, index: range.lowerBound, x: x, y: y(range.lowerBound), showsLabel: range.lowerBound > 0 || dragging == .lower)
                    .gesture(drag(.lower, layer: layer))
                thumbView(.upper, index: range.upperBound, x: x, y: y(range.upperBound), showsLabel: true)
                    .gesture(drag(.upper, layer: layer))
            }
        }
    }

    private func drag(_ which: Thumb, layer: @escaping (CGFloat) -> Int) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                dragging = which
                let index = layer(value.location.y)
                switch which {
                case .lower: range = min(index, range.upperBound)...range.upperBound
                case .upper: range = range.lowerBound...max(index, range.lowerBound)
                }
            }
            .onEnded { _ in dragging = nil }
    }

    private func thumbView(_ which: Thumb, index: Int, x: CGFloat, y: CGFloat, showsLabel: Bool) -> some View {
        let z = scene.layerZ[index].formatted(.number.precision(.fractionLength(2)))
        return ZStack {
            Circle()
                .fill(.background)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 3))
                .frame(width: thumb, height: thumb)
                .shadow(radius: 2, y: 1)
                .frame(width: hit, height: hit)
                .contentShape(Rectangle())
            if showsLabel {
                Text(verbatim: "\(index + 1) · \(z)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .fixedSize()
                    .offset(x: -hit / 2 - 4)
                    .frame(width: 0, alignment: .trailing)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: hit, height: hit)
        .position(x: x, y: y)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(which == .upper
                            ? String(localized: "Top layer", bundle: .module, comment: "Layer slider thumb")
                            : String(localized: "Bottom layer", bundle: .module, comment: "Layer slider thumb"))
        .accessibilityValue(String(localized: "\(index + 1) of \(scene.layers.count), \(z) mm", bundle: .module,
                                   comment: "Layer slider value: layer number, count, height"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            switch which {
            case .lower: range = min(max(range.lowerBound + step, 0), range.upperBound)...range.upperBound
            case .upper: range = range.lowerBound...min(max(range.upperBound + step, range.lowerBound), scene.layers.count - 1)
            }
        }
    }
}

// MARK: Move slider

/// A horizontal slider through the moves of the top layer, with step buttons for fingers.
struct MoveSlider: View {
    let scene: PreviewScene
    let layer: Int
    @Binding var move: Int?

    var body: some View {
        let moves = scene.layers[layer]
        let count = moves.count
        let index = move.map { min(max($0, moves.lowerBound), moves.upperBound - 1) - moves.lowerBound } ?? count - 1
        VStack(spacing: 4) {
            Text(verbatim: description(moves: moves, index: index))
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Button { step(-1, moves: moves, index: index) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(String(localized: "Previous Move", bundle: .module, comment: "Move slider button"))
                Slider(value: Binding(
                    get: { Double(index) },
                    set: { value in
                        let next = Int(value.rounded())
                        move = next >= count - 1 ? nil : moves.lowerBound + next
                    }), in: 0...Double(max(count - 1, 1)))
                .disabled(count < 2)
                .accessibilityLabel(String(localized: "Move", bundle: .module, comment: "Move slider"))
                .accessibilityValue(String(localized: "\(index + 1) of \(count)", bundle: .module, comment: "Move slider value"))
                Button { step(1, moves: moves, index: index) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .accessibilityLabel(String(localized: "Next Move", bundle: .module, comment: "Move slider button"))
            }
            .padding(.horizontal, 4)
            .background(.regularMaterial, in: Capsule())
        }
    }

    private func step(_ delta: Int, moves: Range<Int>, index: Int) {
        let next = min(max(index + delta, 0), moves.count - 1)
        move = next >= moves.count - 1 ? nil : moves.lowerBound + next
    }

    private func description(moves: Range<Int>, index: Int) -> String {
        guard move != nil, !moves.isEmpty else {
            return String(localized: "Layer \(layer + 1): \(moves.count) moves", bundle: .module,
                          comment: "Move slider caption when the whole layer is shown")
        }
        let segment = scene.segments[moves.lowerBound + index]
        let line = scene.toolpath.lines[moves.lowerBound + index]
        let what: String
        switch segment.kind {
        case Toolpath.extrusion: what = scene.featureTable[Int(segment.feature)].localizedName
        case Toolpath.retraction: what = String(localized: "Retraction", bundle: .module, comment: "Move kind")
        default: what = String(localized: "Travel", bundle: .module, comment: "Move kind")
        }
        var parts = [what, "\(segment.speed.formatted(.number.precision(.fractionLength(0)))) mm/s"]
        if segment.kind == Toolpath.extrusion {
            parts.append("\(segment.width.formatted(.number.precision(.fractionLength(2)))) mm")
        }
        parts.append(String(localized: "line \(line)", bundle: .module, comment: "G-code line number"))
        return parts.joined(separator: " · ")
    }
}

// MARK: Legend

/// What the colors mean, with the coloring menu; tap a line type to hide it.
struct LegendView: View {
    let scene: PreviewScene
    @Binding var options: GCodePreview.Options
    let tools: [Color]
    let palette: GCodePreview.Palette
    let startsCollapsed: Bool

    @State private var expanded: Bool?

    var body: some View {
        let isExpanded = expanded ?? !startsCollapsed
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Menu {
                    Picker(String(localized: "Color By", bundle: .module, comment: "Coloring menu"),
                           selection: $options.coloring) {
                        ForEach(GCodePreview.Coloring.allCases, id: \.self) { coloring in
                            Text(coloring.localizedName).tag(coloring)
                        }
                    }
                } label: {
                    Label(options.coloring.localizedName, systemImage: "paintpalette")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                Button {
                    withAnimation(.snappy) { expanded = !isExpanded }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(isExpanded
                                    ? String(localized: "Hide Legend", bundle: .module, comment: "Legend button")
                                    : String(localized: "Show Legend", bundle: .module, comment: "Legend button"))
            }
            if isExpanded {
                // The whole list when the canvas has room; otherwise it scrolls in the space
                // there is, with the indicator shown so the last line types aren't taken
                // for cut off.
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 0) { entries }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { entries }
                    }
                    .scrollIndicators(.visible)
                    .scrollIndicatorsFlash(onAppear: true)
                }
                Divider()
                Toggle(String(localized: "Travel Moves", bundle: .module, comment: "Legend option"),
                       isOn: $options.showsTravelMoves)
                    .font(.subheadline)
                    .tint(palette.travel)
                    .frame(minHeight: 40)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .frame(maxWidth: isExpanded ? 260 : nil, alignment: .leading)
        .fixedSize(horizontal: !isExpanded, vertical: false)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var entries: some View {
        switch options.coloring {
        case .feature:
            ForEach(scene.features, id: \.self) { feature in
                let hidden = options.hiddenFeatures.contains(feature)
                Button {
                    if hidden { options.hiddenFeatures.remove(feature) } else { options.hiddenFeatures.insert(feature) }
                } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(palette[feature]).frame(width: 16, height: 12)
                        Text(feature.localizedName).font(.subheadline)
                        Spacer(minLength: 4)
                        if hidden { Image(systemName: "eye.slash").font(.caption) }
                    }
                    .opacity(hidden ? 0.45 : 1)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(hidden ? [] : .isSelected)
                .accessibilityHint(String(localized: "Shows or hides this line type", bundle: .module, comment: "Legend row hint"))
            }
        case .tool:
            ForEach(0..<scene.toolCount, id: \.self) { tool in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(tools[tool % max(tools.count, 1)]).frame(width: 16, height: 12)
                    Text(String(localized: "Tool \(tool + 1)", bundle: .module, comment: "Legend row")).font(.subheadline)
                }
                .frame(minHeight: 32)
            }
        default:
            let range = scene.ranges[options.coloring] ?? 0...0
            VStack(alignment: .leading, spacing: 4) {
                LinearGradient(colors: palette.gradient, startPoint: .leading, endPoint: .trailing)
                    .frame(height: 12)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                HStack {
                    Text(verbatim: format(range.lowerBound))
                    Spacer()
                    Text(verbatim: format(range.upperBound))
                }
                .font(.caption.monospacedDigit())
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(options.coloring.localizedName)
            .accessibilityValue(String(localized: "From \(format(range.lowerBound)) to \(format(range.upperBound))",
                                       bundle: .module, comment: "Legend range"))
        }
    }

    private func format(_ value: Float) -> String {
        switch options.coloring {
        case .speed: "\(value.formatted(.number.precision(.fractionLength(0)))) mm/s"
        case .fanSpeed: (Double(value)).formatted(.percent.precision(.fractionLength(0)))
        case .layerHeight, .lineWidth: "\(value.formatted(.number.precision(.fractionLength(2)))) mm"
        case .volumetricFlow: "\(value.formatted(.number.precision(.fractionLength(1)))) mm³/s"
        default: value.formatted()
        }
    }
}

// MARK: View menu

/// Reset (tap) and the standard views (hold or click).
struct ViewMenu: View {
    let face: (GCodePreview.Camera.View) -> Void

    var body: some View {
        Menu {
            ForEach(GCodePreview.Camera.View.allCases, id: \.self) { view in
                Button(view.localizedName) { face(view) }
            }
        } label: {
            Image(systemName: "rotate.3d")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
        } primaryAction: {
            face(.iso)
        }
        .accessibilityLabel(String(localized: "Reset View", bundle: .module, comment: "View menu"))
        .accessibilityHint(String(localized: "Hold for top, front, side, and other views", bundle: .module,
                                  comment: "View menu hint"))
    }
}
