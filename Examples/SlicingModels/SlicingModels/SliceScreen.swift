// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import SwiftUI

/// Estimates the slice, runs it with progress and Cancel, and shows the result.
struct SliceScreen: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Group {
            if appModel.input == nil {
                ContentUnavailableView("Not Ready to Slice", systemImage: "square.stack.3d.up",
                                       description: Text("Still to choose: \(appModel.missing.formatted(.list(type: .and)))."))
            } else {
                Form {
                    InputSection()
                    EstimateSection()
                    SliceSection()
                    if case .finished(let result) = appModel.slice {
                        ResultSections(result: result)
                    }
                }
            }
        }
        .navigationTitle("Slice")
        // Estimate whenever the model or a setting changes, before anyone commits to a slice.
        .task(id: appModel.input) { await appModel.updateEstimate() }
    }
}

/// What's about to be sliced.
struct InputSection: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Section {
            LabeledContent("Model", value: appModel.modelFile?.name ?? "")
            LabeledContent("Printer", value: appModel.printer?.name ?? "")
            LabeledContent("Process", value: appModel.process?.name ?? "")
            LabeledContent("Filament", value: appModel.filament?.name ?? "")
        }
    }
}

/// What the slice will take: triangles and peak memory against what the app has now.
struct EstimateSection: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Section {
            switch appModel.currentEstimate {
            case nil, .estimating:
                ProgressView("Estimating…")
            case .estimated(let estimate):
                LabeledContent("Triangles", value: estimate.triangleCount.formatted())
                LabeledContent("Objects", value: estimate.objectCount.formatted())
                LabeledContent("Peak Memory", value: estimate.peakMemory.formatted(.byteCount(style: .memory)))
                if let available = estimate.availableMemory {
                    LabeledContent("Available Now", value: available.formatted(.byteCount(style: .memory)))
                }
                if !estimate.fitsInMemory {
                    // iOS ends an app that runs out of memory without warning, so say so first.
                    Label("This slice may need more memory than the app has. Try a simpler model or fewer copies, or turn supports off.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                ForEach(estimate.notes, id: \.self) { note in
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
            case .failed(let failure):
                FailureView(failure: failure)
            }
        } header: {
            Text("Estimate")
        } footer: {
            if case .estimated(let estimate) = appModel.currentEstimate {
                Text(estimate.isFromEngine ? "Estimated by the engine." : "Estimated by SlicerKit from the triangle count.")
            }
        }
    }
}

/// The Slice button, then the progress with Cancel, then how it ended.
struct SliceSection: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Section {
            switch appModel.slice {
            case .slicing(let stage, let fractionComplete):
                ProgressView(value: fractionComplete) {
                    // Stages are identifiers from the engine; `localizedName` is for people.
                    Text(stage?.localizedName ?? String(localized: "Starting…"))
                } currentValueLabel: {
                    Text(fractionComplete, format: .percent.precision(.fractionLength(0)))
                }
                Button("Cancel", role: .cancel) { appModel.cancelSlice() }
            case .ready, .finished, .cancelled, .failed:
                Button("Slice", systemImage: "square.stack.3d.up") { appModel.startSlice() }
                if case .cancelled = appModel.slice {
                    Text("Cancelled.").foregroundStyle(.secondary)
                }
                if case .failed(let failure) = appModel.slice {
                    FailureView(failure: failure)
                }
            }
        }
    }
}
