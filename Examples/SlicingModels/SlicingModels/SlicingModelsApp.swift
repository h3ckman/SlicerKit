// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Slicing models on iPhone and iPad: import a model, pick a printer, process, and filament,
/// slice it on the device with SlicerKit and OrcaSlicer, then preview and share the G-code.
@main
struct SlicingModelsApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
        }
    }
}
