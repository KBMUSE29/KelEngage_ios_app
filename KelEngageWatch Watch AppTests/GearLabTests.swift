import Foundation
import SceneKit
import simd
import Testing
@testable import KelEngageWatch_Watch_App

struct GearLabTests {
    @Test(arguments: [0.0, 1.3, 40.7]) func helicalTeethMeshAtEveryDepth(t: Double) {
        let a = GearLab.great.cog, b = GearLab.pinion.cog, toward = atan2(b.center.y - a.center.y, b.center.x - a.center.x), turn = 2 * Double.pi
        #expect(abs(hypot(a.center.x - b.center.x, a.center.y - b.center.y) - a.radius - b.radius) < 0.001)
        for depth in [-0.5, 0, 0.5] {
            let angleA = t + GearLab.great.twist * depth, angleB = b.angle(drivenBy: a, at: t) + GearLab.pinion.twist * depth
            let teeth = (toward - angleA) * Double(a.teeth) / turn + (toward + .pi - angleB) * Double(b.teeth) / turn
            #expect(abs(abs(teeth.remainder(dividingBy: 1)) - 0.5) < 0.001)
        }
    }

    @Test func everyPictureIsInTheApp() {
        for (name, _) in GearPictures.all { #expect(GearLab.picture(name) != nil, "\(name)") }
    }

    @Test func partsAreWholeAndFaceOutward() {
        for wheel in [GearLab.great, GearLab.pinion, GearLab.slow] {
            let m = GearMesh.helical(wheel), cog = wheel.cog
            #expect(m.points.count < 65_536 && m.points.count == m.normals.count && m.triangles.count % 3 == 0)
            #expect(m.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 })
            // The outermost points are teeth: their sides must not face the axle.
            #expect(zip(m.points, m.normals).allSatisfy { p, n in hypot(Double(p.x), Double(p.y)) <= cog.radius || p.x * n.x + p.y * n.y > -1 })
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

    /// Repeatable luck.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
    }

    @Test func everyStrikeReachesTheHeartAndNoTwoAreAlike() {
        var splits = Set<Int>(), branches = Set<Int>(), wentThrough = 0
        let wheels = [GearLab.pinion, GearLab.great, GearLab.slow]
        for seed in 0..<80 {
            var dice = Dice(state: UInt64(seed))
            let t = Double(seed) * 0.37, turned = [GearLab.pinion.cog.angle(drivenBy: GearLab.great.cog, at: t), t, -t * 0.3]
            let bolt = Lightning(wheels, turned: turned, heart: GearLab.heart, using: &dice)
            for arc in bolt.arcs {
                let line = arc.points.map { bolt.world($0, turned) }
                #expect(zip(line, line.dropFirst()).allSatisfy { simd_distance($0, $1) < 9 }, "strike \(seed)")
                #expect(zip(arc.points, arc.points.dropFirst()).allSatisfy { $0.time <= $1.time })
                if !arc.isBranch { #expect(simd_distance(line[line.count - 1], GearLab.heart) < 14) }
            }
            let trunks = bolt.arcs.filter { !$0.isBranch }
            splits.insert(trunks.count); branches.insert(bolt.arcs.count - trunks.count)
            if trunks.contains(where: { $0.points.contains { $0.at.z < -34 } }) { wentThrough += 1 }
            #expect(bolt.arcs.count <= 44)
            #expect(bolt.shape(grown: 1, after: 0.05, turned: turned, eye: [0, 0, 800]) != nil)
        }
        #expect(splits == [1, 2, 3] && branches.count > 8 && (16...72).contains(wentThrough))
    }
}
