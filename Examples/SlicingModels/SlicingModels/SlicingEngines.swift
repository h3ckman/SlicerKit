// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import SlicerKitOrca
#if canImport(SlicerKitPrusa)
import SlicerKitPrusa
#endif

/// The slicers this app links. It's the one place that names any: everything else works with
/// `SlicingEngine`, so another slicer is one more line here and its product in the project.
enum SlicingEngines {
    static let all: [any SlicingEngine] = {
        var engines: [any SlicingEngine] = [OrcaSlicerEngine()]
        #if canImport(SlicerKitPrusa)
        engines.append(PrusaSlicerEngine())
        #endif
        return engines
    }()
}
