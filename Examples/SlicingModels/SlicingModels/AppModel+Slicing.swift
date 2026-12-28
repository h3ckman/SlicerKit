// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit
import SlicerKit
import UIKit

/// What a slice needs: the plate and the configuration.
struct SliceInput: Hashable, Sendable {
    var plate: Plate
    var configuration: SlicingSession.Configuration
}

/// An estimate and the input it's for, so a change of model or setting shows a fresh one.
struct EstimateRecord {
    enum State {
        case estimating
        case estimated(SlicingSession.Estimate)
        case failed(Failure)
    }

    let input: SliceInput
    var state: State
}

/// Where the slice stands.
enum SliceState {
    case ready
    case slicing(stage: SlicingSession.Stage?, fractionComplete: Double)
    case finished(SliceResult)
    case cancelled
    case failed(Failure)
}

/// A finished slice: the file with its statistics and provenance, what the check found in it,
/// and a source for the preview screen.
struct SliceResult {
    let file: GCodeFile
    /// Only a file that passes can be shared.
    let check: GCodeGuard.Report
    let printerName: String
    let preview: GCodeSource
}

/// An error as the sample shows it: what happened, why, and what to try. SlicerKit's errors
/// are `LocalizedError`s with a recovery suggestion.
struct Failure: Hashable {
    let description: String
    let reason: String?
    let suggestion: String?

    init(_ error: any Error) {
        description = error.localizedDescription
        reason = (error as? LocalizedError)?.failureReason
        suggestion = (error as? LocalizedError)?.recoverySuggestion
    }
}

extension AppModel {
    var isSlicing: Bool {
        if case .slicing = slice { true } else { false }
    }

    /// Estimates the current input unless that's done. The slice screen calls it from
    /// `task(id:)`, so changing the model or a setting estimates again.
    func updateEstimate() async {
        guard let input, estimate?.input != input else { return }
        estimate = EstimateRecord(input: input, state: .estimating)
        let state: EstimateRecord.State
        do {
            let session = try await makeSession(for: input)
            state = .estimated(try await session.estimate())
        } catch {
            state = .failed(Failure(error))
        }
        // A newer input may have started its own estimate in the meantime.
        if estimate?.input == input {
            estimate?.state = state
        }
    }

    /// Slices the current input into a G-code file, reporting stages and progress in `slice`.
    func startSlice() {
        guard let input, let modelFile, !isSlicing else { return }
        slice = .slicing(stage: nil, fractionComplete: 0)
        isCancelRequested = false
        Task { await run(input, name: modelFile.name) }
    }

    /// Cancels the slice in progress. The session ends it cleanly and reports
    /// `processingCancelled`.
    func cancelSlice() {
        // Cancel can come before the session exists; `run` checks the flag once it does.
        isCancelRequested = true
        session?.cancel()
    }

    private func run(_ input: SliceInput, name: String) async {
        var input = input
        // A hot device or Low Power Mode: fewer worker threads, so the system throttles less.
        if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) || ProcessInfo.processInfo.isLowPowerModeEnabled {
            input.configuration.maximumThreadCount = 2
        }
        beginBackgroundTime()
        defer {
            session = nil
            endBackgroundTime()
        }
        do {
            let folder = URL.cachesDirectory.appending(path: "Sliced", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = folder.appending(path: "\(name).gcode")

            let session = try await makeSession(for: input)
            self.session = session
            try session.process(requests: [.gcode(to: output)])
            if isCancelRequested { session.cancel() }
            slice = try await follow(session, input, name: name)
        } catch {
            slice = .failed(Failure(error))
        }
    }

    /// Reads the session's outputs until the request ends, updating `slice` with each stage
    /// and fraction, and returns how it ended.
    private func follow(_ session: SlicingSession, _ input: SliceInput, name: String) async throws -> SliceState {
        var stage: SlicingSession.Stage?
        var file: GCodeFile?
        var failure: Failure?
        // A session's outputs go on until the session ends, so stop at the end of this call.
        for try await output in session.outputs {
            switch output {
            case .requestProgressInfo(_, let info):
                stage = info.stage ?? stage
            case .requestProgress(_, let fractionComplete):
                slice = .slicing(stage: stage, fractionComplete: fractionComplete)
            case .requestComplete(_, .gcode(let result)):
                file = result
            case .requestError(_, let error):
                failure = Failure(error)
            case .processingComplete, .processingCancelled:
                // Critical memory pressure cancels too, after a `.insufficientMemory` error.
                if let failure { return .failed(failure) }
                if case .processingCancelled = output { return .cancelled }
                guard let file else {
                    return .failed(Failure(SlicingSession.Error.engine(message: String(localized: "The engine finished without a G-code file."))))
                }
                let preview = GCodeSource(name: name, url: file.url, isSecurityScoped: false)
                let check = try await file.check(for: input.configuration.printer)
                return .finished(SliceResult(file: file, check: check, printerName: input.configuration.printer?.name ?? "", preview: preview))
            default:
                // Warnings arrive here as they happen; the finished file carries them too.
                continue
            }
        }
        return .cancelled
    }

    /// Creating a session starts an engine instance: blocking work, so do it off the main actor.
    private func makeSession(for input: SliceInput) async throws -> SlicingSession {
        let engine = self.engine
        return try await Task.detached(priority: .userInitiated) {
            try SlicingSession(engine: engine, plate: input.plate, configuration: input.configuration)
        }.value
    }

    // MARK: Background time

    /// Asks for time to finish if the person leaves the app mid-slice. When the time runs
    /// out, the slice is cancelled cleanly rather than suspended halfway.
    ///
    /// On iOS and iPadOS 26 and later, an app can instead submit a `BGContinuedProcessingTask`
    /// and add `session.progress` as a child of the task's progress; see the README.
    private func beginBackgroundTime() {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Slicing") { [weak self] in
            self?.cancelSlice()
            self?.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

extension GCodeFile {
    /// Checks the file against the printer it was sliced for: the bed and the height come from the
    /// printer's profile, and the rest (nozzle, filament) from what the slicer wrote in the file.
    func check(for printer: PrinterProfile?) async throws -> GCodeGuard.Report {
        var limits = GCodeGuard.Configuration()
        limits.bedShape = printer?.bedOutline
        limits.maximumZ = printer?.printableHeight
        return try await GCodeGuard(configuration: limits).check(contentsOf: url)
    }
}
