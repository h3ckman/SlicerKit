// SPDX-License-Identifier: MPL-2.0
import simd

extension GCodePreview {
    /// Where the preview looks from: a turntable camera that orbits a target point.
    ///
    /// Coordinates are the printer's, in millimeters with Z up: the origin at the bed's
    /// front-left corner, +X to the right, +Y toward the back. The camera never rolls.
    ///
    /// The same conventions as Forge's plate canvas, so an app can hand the viewpoint from
    /// one to the other: `yaw` 0 puts the camera in front of the bed looking toward +Y, and
    /// `pitch` is the angle above the bed plane.
    public struct Camera: Hashable, Sendable {
        /// The point the camera orbits and looks at, in millimeters.
        public var target: SIMD3<Float>
        /// Rotation about +Z in radians; 0 looks from the front (−Y), π/2 from the right (+X).
        public var yaw: Float
        /// Angle above the bed plane in radians, from −85° (slightly below) to +89° (top down).
        public var pitch: Float
        /// Distance from the target in millimeters.
        public var distance: Float
        /// Vertical field of view in radians.
        public var verticalFieldOfView: Float

        public init(target: SIMD3<Float>, yaw: Float = 0, pitch: Float = Self.defaultPitch, distance: Float,
                    verticalFieldOfView: Float = Self.defaultFieldOfView) {
            self.target = target
            self.yaw = yaw
            self.pitch = min(max(pitch, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
            self.distance = distance
            self.verticalFieldOfView = verticalFieldOfView
        }

        /// 30° above the bed plane.
        public static let defaultPitch: Float = 30 * .pi / 180
        /// 40°.
        public static let defaultFieldOfView: Float = 40 * .pi / 180
        /// −85° to +89°.
        public static let pitchRange: ClosedRange<Float> = (-85 * .pi / 180)...(89 * .pi / 180)

        /// Where the camera is, in millimeters.
        public var position: SIMD3<Float> {
            let flat = cos(pitch)
            return target + distance * SIMD3(flat * sin(yaw), -flat * cos(yaw), sin(pitch))
        }

        /// The camera's placement in the scene (camera-to-world), looking down its −Z axis
        /// with +Y up, as RealityKit and Metal cameras expect.
        public var transform: simd_float4x4 { viewMatrix.inverse }

        /// World-to-camera.
        var viewMatrix: simd_float4x4 {
            let eye = position
            let forward = simd_normalize(target - eye)
            var right = simd_cross(forward, SIMD3(0, 0, 1))
            if simd_length(right) < 1e-5 { right = SIMD3(cos(yaw), sin(yaw), 0) }
            right = simd_normalize(right)
            let up = simd_cross(right, forward)
            return simd_float4x4(rows: [
                SIMD4(right.x, right.y, right.z, -simd_dot(right, eye)),
                SIMD4(up.x, up.y, up.z, -simd_dot(up, eye)),
                SIMD4(-forward.x, -forward.y, -forward.z, simd_dot(forward, eye)),
                SIMD4(0, 0, 0, 1),
            ])
        }

        /// Right-handed perspective with Metal's 0…1 depth range.
        func projectionMatrix(aspectRatio: Float, near: Float, far: Float) -> simd_float4x4 {
            let y = 1 / tan(verticalFieldOfView / 2)
            let x = y / max(aspectRatio, 1e-3)
            let z = far / (near - far)
            return simd_float4x4(rows: [
                SIMD4(x, 0, 0, 0),
                SIMD4(0, y, 0, 0),
                SIMD4(0, 0, z, z * near),
                SIMD4(0, 0, -1, 0),
            ])
        }

        // MARK: Framing

        /// A camera that shows `bounds` whole from the default angle, in a view of the given
        /// width-to-height ratio.
        public static func fitting(_ bounds: Bounds, aspectRatio: Float, yaw: Float = 0,
                                   pitch: Float = defaultPitch) -> Camera {
            var camera = Camera(target: bounds.center, yaw: yaw, pitch: pitch, distance: 1)
            camera.distance = camera.fittingDistance(bounds, aspectRatio: aspectRatio)
            return camera
        }

        /// The distance at which a sphere around `bounds` fills the narrower field of view,
        /// with a 10% margin.
        func fittingDistance(_ bounds: Bounds, aspectRatio: Float) -> Float {
            let radius = max(simd_length(bounds.size) / 2, 1)
            let horizontal = 2 * atan(tan(verticalFieldOfView / 2) * aspectRatio)
            let narrowest = min(verticalFieldOfView, horizontal)
            return radius / sin(narrowest / 2) * 1.1
        }

        /// The default angle (⌘0 resets to it) and the six standard views of desktop slicers,
        /// in the preview's view menu.
        public enum View: Int, CaseIterable, Sendable {
            case iso, top, bottom, front, rear, left, right
        }

        /// This camera turned to face one of the standard views, keeping its target and distance.
        public func facing(_ view: View) -> Camera {
            var camera = self
            switch view {
            case .iso: camera.yaw = 0; camera.pitch = Self.defaultPitch
            case .top: camera.yaw = 0; camera.pitch = Self.pitchRange.upperBound
            case .bottom: camera.yaw = 0; camera.pitch = Self.pitchRange.lowerBound
            case .front: camera.yaw = 0; camera.pitch = 0
            case .rear: camera.yaw = .pi; camera.pitch = 0
            case .left: camera.yaw = -.pi / 2; camera.pitch = 0
            case .right: camera.yaw = .pi / 2; camera.pitch = 0
            }
            return camera
        }

        // MARK: Gestures (Forge's 3D-canvas conventions)

        /// 0.4° per point of drag.
        static let orbitRate: Float = 0.4 * .pi / 180
        /// 15° per key press.
        static let orbitStep: Float = 15 * .pi / 180
        /// 1.15× per wheel notch or key press.
        static let zoomStep: Float = 1.15

        /// Turns the camera for a drag of `translation` points (positive y is up): the model
        /// follows the finger, so dragging right turns the turntable right and dragging
        /// down tilts the top toward the viewer, raising the camera.
        mutating func orbit(by translation: SIMD2<Float>) {
            yaw -= translation.x * Self.orbitRate
            pitch = min(max(pitch - translation.y * Self.orbitRate, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
            yaw = remainder(yaw, 2 * .pi)
        }

        /// Moves the target so the point under the finger (at the target's depth) follows a
        /// drag of `translation` points in a view `viewHeight` points tall. Positive y is up.
        mutating func pan(by translation: SIMD2<Float>, viewHeight: Float) {
            let worldPerPoint = 2 * distance * tan(verticalFieldOfView / 2) / max(viewHeight, 1)
            let view = viewMatrix
            let right = SIMD3(view.columns.0.x, view.columns.1.x, view.columns.2.x)
            let up = SIMD3(view.columns.0.y, view.columns.1.y, view.columns.2.y)
            target -= (right * translation.x + up * translation.y) * worldPerPoint
        }

        /// Dollies toward the target: a factor above 1 moves closer.
        mutating func zoom(by factor: Float, limits: ClosedRange<Float>) {
            distance = min(max(distance / max(factor, 1e-3), limits.lowerBound), limits.upperBound)
        }

        /// The distances the camera may take for a scene whose home distance is `home`.
        static func distanceLimits(home: Float) -> ClosedRange<Float> {
            min(20, home * 0.25)...(home * 4)
        }

        /// A camera part way from `self` to `other` (`t` from 0 to 1), turning the short way.
        func interpolated(to other: Camera, t: Float) -> Camera {
            let s = t * t * (3 - 2 * t)
            var turn = remainder(other.yaw - yaw, 2 * .pi)
            if turn.isNaN { turn = 0 }
            return Camera(target: target + (other.target - target) * s, yaw: yaw + turn * s,
                          pitch: pitch + (other.pitch - pitch) * s,
                          distance: distance * pow(other.distance / distance, s),
                          verticalFieldOfView: verticalFieldOfView + (other.verticalFieldOfView - verticalFieldOfView) * s)
        }
    }

    /// An axis-aligned box in millimeters.
    public struct Bounds: Hashable, Sendable {
        public var min: SIMD3<Float>
        public var max: SIMD3<Float>
        public init(min: SIMD3<Float>, max: SIMD3<Float>) { self.min = min; self.max = max }
        public var center: SIMD3<Float> { (min + max) / 2 }
        public var size: SIMD3<Float> { max - min }
    }
}
