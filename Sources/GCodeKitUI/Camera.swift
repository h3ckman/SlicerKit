// SPDX-License-Identifier: MPL-2.0
@_exported import Viewport

extension GCodePreview {
    /// Where the preview looks from: the shared viewport camera, so an app can hand the
    /// viewpoint between the preview and its other 3D views (``Viewport/ViewportCamera``).
    public typealias Camera = ViewportCamera

    /// An axis-aligned box in millimeters (``Viewport/ViewportBounds``).
    public typealias Bounds = ViewportBounds
}
