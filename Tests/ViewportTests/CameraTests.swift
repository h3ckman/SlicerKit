// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import Viewport

func close(_ a: Float, _ b: Float, _ tolerance: Float = 1e-3) -> Bool { abs(a - b) < tolerance }
func close(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-3) -> Bool { length(a - b) < tolerance }
func close(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 0.5) -> Bool { abs(a - b) < tolerance }

let viewSize = CGSize(width: 800, height: 600)
/// An Ender-3-sized build volume.
let volume = ViewportBounds(min: SIMD3(0, 0, 0), max: SIMD3(235, 235, 250))

@Suite("Viewport camera")
struct CameraTests {
    @Test("Z up, yaw 0 looks from the front, no roll")
    func conventions() {
        let front = ViewportCamera(target: .zero, yaw: 0, pitch: 0, distance: 100)
        #expect(close(front.position, SIMD3(0, -100, 0)))
        #expect(close(front.right, SIMD3(1, 0, 0)))
        #expect(close(front.up, SIMD3(0, 0, 1)))
        let right = ViewportCamera(target: .zero, yaw: .pi / 2, pitch: 0, distance: 100)
        #expect(close(right.position, SIMD3(100, 0, 0)))
        let above = ViewportCamera(target: .zero, distance: 100)
        #expect(above.position.z > 0 && above.position.y < 0)
        #expect(close(ViewportCamera.defaultFieldOfView, 40 * .pi / 180))
        for yaw in stride(from: Float(-3), through: 3, by: 0.5) {
            #expect(close(ViewportCamera(target: .zero, yaw: yaw, pitch: 0.7, distance: 50).right.z, 0), "never rolls")
        }
    }

    @Test("Home fits the whole box with a margin, from the front, 30° up", arguments: [0.5, 4.0 / 3, 2.2])
    func homeFitsTheBox(aspect: Double) {
        let size = CGSize(width: 600 * aspect, height: 600)
        let camera = ViewportCamera.home(fitting: volume, in: size)
        #expect(camera.yaw == 0 && close(camera.pitch, 30 * .pi / 180))
        #expect(close(camera.target, volume.center))
        for corner in corners(volume) {
            let point = camera.project(corner, in: size)!.point
            #expect(point.x > 0 && point.x < size.width && point.y > 0 && point.y < size.height)
        }
        #expect(close(camera.distance, ViewportCamera.fitting(volume, aspectRatio: Float(aspect)).distance, 0.5))
    }

    @Test("Home fits the visible part of the view, above a bottom sheet, looking at the focus")
    func homeFitsTheVisibleArea() {
        let phone = CGSize(width: 402, height: 874)
        let sheet = ViewportInsets(bottom: 520)
        let focus = SIMD3<Float>(117.5, 117.5, 62.5)
        let camera = ViewportCamera.home(fitting: volume, focus: focus, in: phone, obscured: sheet)
        for corner in corners(volume) {
            let point = camera.project(corner, in: phone)!.point
            #expect(point.x > 0 && point.x < phone.width && point.y > 0 && point.y < phone.height - sheet.bottom)
        }
        let center = camera.project(focus, in: phone)!.point
        #expect(close(center.x, phone.width / 2) && close(center.y, (phone.height - sheet.bottom) / 2))
        #expect(camera.distance > ViewportCamera.home(fitting: volume, focus: focus, in: phone).distance)
    }

    @Test("Projecting and casting a ray agree")
    func projectAndRay() {
        var camera = ViewportCamera.home(fitting: volume, in: viewSize)
        camera.orbit(by: CGSize(width: 37, height: -12))
        let world = SIMD3<Float>(50, 80, 20)
        let screen = camera.project(world, in: viewSize)!.point
        let ray = camera.ray(through: screen, in: viewSize)
        #expect(close(ray.point(at: dot(world - ray.origin, ray.direction)), world, 1e-2))
        #expect(camera.project(camera.position - camera.forward, in: viewSize) == nil, "behind the camera")
    }

    @Test("Orbiting: the model follows the finger, 0.4° a point; pitch clamps")
    func orbit() {
        var camera = ViewportCamera(target: .zero, yaw: 0, pitch: 0.3, distance: 100)
        camera.orbit(by: CGSize(width: 10, height: 0))
        #expect(close(camera.yaw, -10 * 0.4 * .pi / 180), "dragging right turns the turntable right")
        camera.orbit(by: CGSize(width: 0, height: 10))
        #expect(camera.pitch > 0.3, "dragging down raises the camera")
        camera.orbit(by: CGSize(width: 0, height: 100_000))
        #expect(camera.pitch == ViewportCamera.pitchRange.upperBound)
        camera.orbit(by: CGSize(width: 0, height: -100_000))
        #expect(camera.pitch == ViewportCamera.pitchRange.lowerBound)
        camera.orbit(by: CGSize(width: 10_000, height: 0))
        #expect(abs(camera.yaw) <= .pi)
    }

    @Test("Panning keeps the point under the fingers under them")
    func pan() {
        var camera = ViewportCamera(target: SIMD3(50, 50, 10), yaw: 0.4, pitch: 0.5, distance: 120)
        let point = SIMD3<Float>(50, 50, 10)
        let before = camera.project(point, in: viewSize)!.point
        camera.pan(by: CGSize(width: 40, height: 25), viewHeight: viewSize.height)
        let after = camera.project(point, in: viewSize)!.point
        #expect(close(after.x - before.x, 40) && close(after.y - before.y, 25))
    }

    @Test("Zoom dollies within 20 mm (or a quarter of home) and four times home")
    func zoom() {
        var camera = ViewportCamera(target: .zero, distance: 100)
        camera.zoom(by: 2, limits: ViewportCamera.distanceLimits(home: 400))
        #expect(camera.distance == 50)
        camera.zoom(by: 1_000, limits: ViewportCamera.distanceLimits(home: 400))
        #expect(camera.distance == 20)
        camera.zoom(by: 0.0001, limits: ViewportCamera.distanceLimits(home: 400))
        #expect(camera.distance == 1_600)
        #expect(ViewportCamera.distanceLimits(home: 40).lowerBound == 10, "small things can be inspected closely")
        camera.zoom(by: .nan, limits: 1...10_000)
        #expect(camera.distance == 1_600)
    }

    @Test("Standard views, and turning the short way")
    func viewsAndInterpolation() {
        let camera = ViewportCamera(target: .zero, distance: 100)
        #expect(camera.facing(.top).position.z > 99)
        #expect(camera.facing(.bottom).position.z < -99)
        #expect(camera.facing(.rear).position.y > 99)
        #expect(camera.facing(.front).position.y < -99)
        #expect(camera.facing(.left).position.x < -99)
        #expect(camera.facing(.right).position.x > 99)
        let halfway = ViewportCamera(target: .zero, yaw: 3, distance: 100)
            .interpolated(to: ViewportCamera(target: .zero, yaw: -3, distance: 200), t: 0.5)
        #expect(abs(halfway.yaw) > 3, "through ±π, not through 0")
        #expect(close(halfway.distance, 100 * Float(2).squareRoot(), 0.01))
    }

    @Test("The camera saves and restores")
    func codable() throws {
        var camera = ViewportCamera.home(fitting: volume, in: viewSize)
        camera.orbit(by: CGSize(width: 12, height: 34))
        let data = try JSONEncoder().encode(camera)
        #expect(try JSONDecoder().decode(ViewportCamera.self, from: data) == camera)
    }
}

func corners(_ box: ViewportBounds) -> [SIMD3<Float>] {
    var result: [SIMD3<Float>] = []
    for x in [box.min.x, box.max.x] { for y in [box.min.y, box.max.y] { for z in [box.min.z, box.max.z] {
        result.append(SIMD3(x, y, z))
    } } }
    return result
}
