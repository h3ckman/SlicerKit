# Slicing in the background

Keep a slice running when people leave your app, show its progress in the system, and stop
cleanly when the system asks.

## Overview

A slice that takes more than a few seconds may outlast the person's attention: they switch to
another app, or lock the device. On iOS and iPadOS 26 and later, a
[`BGContinuedProcessingTask`](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask)
lets work the person started in the foreground keep running in the background, with its
progress shown by the system. On earlier versions, a background task gives the slice a short
grace period to finish.

The session's ``SlicingSession/progress`` is a Foundation `Progress`, so it plugs into both.
It covers the current `process(requests:)` call, 1,000 units per request.

### Show progress in your app

Use the session's progress with `ProgressView`, or follow the outputs for the stage:

```swift
ProgressView(session.progress)
```

``SlicingSession/Output/requestProgressInfo(_:_:)`` reports the engine's current
``SlicingSession/Stage``; show its ``SlicingSession/Stage/localizedName`` so a slow phase,
such as generating supports, never looks like a hang.

### Continue in the background on iOS 26 and later

Ask for a continued-processing task only for slices still running after a few seconds, so
quick slices never show system UI. Add a wildcard identifier, such as
`com.example.MyApp.slice.*`, to `BGTaskSchedulerPermittedIdentifiers` in your app's
Info.plist. Then register a handler and submit a request with a unique identifier for each
slice. The handler adds the session's progress to the task's, so the system shows it, and
cancels the session if the task expires:

```swift
import BackgroundTasks
import SlicerKit

@available(iOS 26, *)
@MainActor
final class BackgroundSlicing {
    private var task: BGContinuedProcessingTask?
    private var isFinished = false

    func begin(_ session: SlicingSession, title: String) throws {
        let identifier = "com.example.MyApp.slice.\(UUID().uuidString)"
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            task.progress.totalUnitCount = 1
            task.progress.addChild(session.progress, withPendingUnitCount: 1)
            task.expirationHandler = { session.cancel() }
            MainActor.assumeIsolated {
                if self.isFinished { task.setTaskCompleted(success: true) } else { self.task = task }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title,
                                                       subtitle: "Slicing")
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
    }

    func end(success: Bool) {
        isFinished = true
        task?.setTaskCompleted(success: success)
        task = nil
    }
}
```

Start the slice, ask for the task if it's still running a few seconds later, and end the task
when the outputs end:

```swift
let background = BackgroundSlicing()
try session.process(requests: [.gcode(to: outputURL)])
Task {
    try await Task.sleep(for: .seconds(4))
    if session.isProcessing { try background.begin(session, title: "Bracket") }
}

var succeeded = false
for try await output in session.outputs {
    if case .requestComplete(_, .gcode(let file)) = output {
        result = file
        succeeded = true
    }
}
background.end(success: succeeded)
```

The system or the person can stop a continued-processing task at any time. The expiration
handler cancels the session: the engine stops, removes the partial file, and the outputs end
with ``SlicingSession/Output/processingCancelled``. Tell the person the slice stopped, and
offer to start it again.

### Finish a slice on earlier versions

Before iOS 26, ask for a short grace period when the app moves to the background, and cancel
the slice if it runs out:

```swift
let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Slice") {
    session.cancel()
}
// When the outputs end:
UIApplication.shared.endBackgroundTask(backgroundTask)
```

### Cancel from anywhere

``SlicingSession/cancel()`` returns at once and can be called from any thread or actor. When
you slice with ``SlicingSession/slice(_:with:configuration:to:)``, cancelling the calling task
does the same and throws `CancellationError`. Engines with the ``EngineCapability/cancel``
capability usually stop within half a second. On a heavy plate it can take longer.

## See Also

- <doc:KeepingMemoryInCheck>
