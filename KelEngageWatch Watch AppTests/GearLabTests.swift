import Foundation
import SceneKit
import simd
import Testing
@testable import KelEngageWatch_Watch_App

struct GearLabTests {
    @Test(arguments: [0.0, 1.3, 40.7]) func helicalTeethMeshAtEveryDepth(t: Double) {
        let a = GearLab.great, b = GearLab.pinion, toward = atan2(b.center.y - a.center.y, b.center.x - a.center.x), turn = 2 * Double.pi
        #expect(abs(hypot(a.center.x - b.center.x, a.center.y - b.center.y) - a.radius - b.radius) < 0.001)
        for depth in [-0.5, 0, 0.5] {
            let angleA = t + GearLab.twist(of: a) * depth, angleB = b.angle(drivenBy: a, at: t) + GearLab.twist(of: b) * depth
            let teeth = (toward - angleA) * Double(a.teeth) / turn + (toward + .pi - angleB) * Double(b.teeth) / turn
            #expect(abs(abs(teeth.remainder(dividingBy: 1)) - 0.5) < 0.001)
        }
    }

    @Test func partsAreWholeAndFaceOutward() {
        for (cog, twist) in [(GearLab.great, 0.3), (GearLab.pinion, -0.5)] {
            let m = GearMesh.helical(cog, thick: 16, twist: twist, spokes: 5, sweep: 0.4)
            #expect(m.points.count < 65_536 && m.points.count == m.normals.count && m.triangles.count % 3 == 0)
            #expect(m.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 })
            // The outermost points are teeth: their sides must not face the axle.
            for (p, n) in zip(m.points, m.normals) where hypot(Double(p.x), Double(p.y)) > cog.radius { #expect(p.x * n.x + p.y * n.y > -1) }
        }
    }

    private func tilted(_ angle: Double, about axis: SIMD3<Double>) -> simd_double3x3 {
        simd_double3x3(simd_quatd(angle: angle, axis: axis)).transpose   // The room as seen from the turned watch.
    }

    @Test func eyesStayPutWhileTheWristTurnsThenSettle() {
        var eyes = EyeGuess()
        #expect(simd_length(eyes.look(tilted(0, about: [0, 1, 0]), after: 0.03)) < 0.001)
        // The right edge turns away from the viewer: the eyes are now to the left of straight on.
        let turned = tilted(0.35, about: [0, 1, 0]), seen = eyes.look(turned, after: 0.03)
        #expect(seen.x < -0.3 && abs(seen.y) < 0.001)
        var after = seen
        for _ in 0..<1200 { after = eyes.look(turned, after: 1 / 30) }
        #expect(simd_length(after) < 0.01)
    }

    @Test func aBigTurnNeverLosesTheView() {
        var eyes = EyeGuess()
        _ = eyes.look(tilted(0, about: [1, 0, 0]), after: 0.03)
        for angle in [1.0, 2, 3.1] { #expect(simd_length(eyes.look(tilted(angle, about: [1, 0, 0]), after: 0.03)) < 0.9) }
    }

    @Test func whatIsOnTheGlassStaysPutAndWhatIsBehindFollowsTheEyes() {
        let size = CGSize(width: 184, height: 224)
        func shown(_ p: SIMD3<Double>, eye: SIMD3<Double>) -> Double {
            let m = EyeGuess.window(size, eye: eye), q = p - eye
            return (q.x * Double(m.m11) + q.z * Double(m.m31)) / -q.z
        }
        #expect(abs(shown([92, 0, 0], eye: [300, 50, 800]) - 1) < 0.001)
        #expect(abs(shown([-92, 0, 0], eye: [300, 50, 800]) + 1) < 0.001)
        #expect(shown([0, 0, -60], eye: [300, 0, 800]) > 0.15)
    }

    @Test(arguments: [1.0, -1.0]) func lightningRunsFromWheelToWheelToTheHeart(side: Double) {
        for t in [0.0, 2.2, 9.1] {
            let path = GearLab.bolt(great: t, pinion: GearLab.pinion.angle(drivenBy: GearLab.great, at: t), side: side)
            for (a, b) in zip(path, path.dropFirst()) { #expect(simd_distance(a, b) < 10) }
            let end = path[path.count - 1]
            #expect(hypot(Double(end.x) - GearLab.great.center.x, Double(end.y) - GearLab.great.center.y) < 18)
        }
    }
}
