// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The models to slice together, in millimeters with Z up.
///
/// TODO(M1): in-memory meshes, transforms, and per-object overrides.
public struct Plate: Sendable, Hashable {
    /// One model on the plate.
    public struct Model: Sendable, Hashable {
        /// A model file (STL, 3MF, or OBJ, as the engine's capabilities allow).
        public var url: URL
        /// The object's name in the G-code (object labels) and in warnings.
        public var name: String
        /// How many instances to print. Engines slice copies once and place instances.
        public var copies: Int

        public init(url: URL, name: String? = nil, copies: Int = 1) {
            self.url = url
            self.name = name ?? url.deletingPathExtension().lastPathComponent
            self.copies = copies
        }
    }

    public var models: [Model]

    public init(models: [Model]) {
        self.models = models
    }

    /// A plate with one copy of each model file.
    public init(modelsAt urls: [URL]) {
        self.init(models: urls.map { Model(url: $0) })
    }
}
