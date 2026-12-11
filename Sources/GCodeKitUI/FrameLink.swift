// SPDX-License-Identifier: MPL-2.0
import MetalKit
import QuartzCore

/// Draws a preview's frames in step with the display: one a refresh while something keeps
/// changing (a gesture, scrubbing, an animated camera), none once it stops. It asks for the
/// display's full rate, up to 120 Hz on ProMotion screens; on iPhone the app also needs
/// `CADisableMinimumFrameDurationOnPhone` in its Info.plist to go above 60.
@MainActor
final class FrameLink {
    /// The rate range frames are asked for while drawing.
    static let frameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)

    private let draw: @MainActor () -> Void
    /// Made and invalidated on the main thread (previews are released there by SwiftUI).
    private nonisolated(unsafe) var link: CADisplayLink?
    private var needsDraw = false

    init(view: MTKView, draw: @escaping @MainActor () -> Void) {
        self.draw = draw
        let proxy = FrameLinkProxy()
        #if canImport(UIKit)
        let link = CADisplayLink(target: proxy, selector: #selector(FrameLinkProxy.step(_:)))
        #else
        let link = view.displayLink(target: proxy, selector: #selector(FrameLinkProxy.step(_:)))
        #endif
        link.preferredFrameRateRange = Self.frameRateRange
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        proxy.owner = self
    }

    /// Asks for a frame at the next refresh.
    func request() {
        needsDraw = true
        link?.isPaused = false
    }

    fileprivate func step(_ link: CADisplayLink) {
        guard needsDraw else {
            link.isPaused = true
            return
        }
        needsDraw = false
        draw()
    }

    deinit {
        link?.invalidate()
    }
}

/// Holds the frame link weakly, so the display link (which retains its target) doesn't keep
/// it alive.
@MainActor
private final class FrameLinkProxy: NSObject {
    weak var owner: FrameLink?

    @objc func step(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.step(link)
    }
}
