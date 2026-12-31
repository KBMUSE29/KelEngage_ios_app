import Foundation
import SceneKit
import simd
import Testing
@testable import KelEngageWatch_Watch_App

struct GearClockTests {
    private static let pairs: [(GearWheel, GearWheel)] = GearClock.corners.map { (GearClock.ring, $0) } + GearClock.helpers.map { (GearClock.corners[0], $0) }
        + [(GearClock.second, GearClock.left), (GearClock.second, GearClock.right), (GearClock.left, GearClock.low), (GearClock.right, GearClock.side)] + GearClock.far.map { (GearClock.great, $0) }

    @Test(arguments: [0.0, 1.3, 40.7]) func helicalTeethMeshAtEveryDepth(t: Double) {
        for (one, other) in Self.pairs {
            let a = one.cog, b = other.cog, toward = atan2(b.center.y - a.center.y, b.center.x - a.center.x), turn = 2 * Double.pi
            #expect(abs(hypot(a.center.x - b.center.x, a.center.y - b.center.y) - a.radius - b.radius) < 0.001 && one.level == other.level)
            for depth in [-0.5, 0, 0.5] {
                let angleA = t + one.twist * depth, angleB = b.angle(drivenBy: a, at: t) + other.twist * depth
                let teeth = (toward - angleA) * Double(a.teeth) / turn + (toward + .pi - angleB) * Double(b.teeth) / turn
                #expect(abs(abs(teeth.remainder(dividingBy: 1)) - 0.5) < 0.001)
            }
        }
    }

    @Test func wheelsThatDontMeshDontTouch() {
        let front = [GearClock.ring] + GearClock.corners + GearClock.helpers, middle = [GearClock.second, GearClock.left, GearClock.right, GearClock.low, GearClock.side], back = [GearClock.great] + GearClock.far
        func same(_ a: GearWheel, _ b: GearWheel) -> Bool { a.cog.center == b.cog.center }
        for layer in [front, middle, back] {
            for i in layer.indices { for j in layer.indices.dropFirst(i + 1) {
                let a = layer[i], b = layer[j]
                guard !Self.pairs.contains(where: { same($0.0, a) && same($0.1, b) || same($0.0, b) && same($0.1, a) }) else { continue }
                #expect(hypot(a.cog.center.x - b.cog.center.x, a.cog.center.y - b.cog.center.y) > a.cog.radius + b.cog.radius + a.tooth * 0.5 + b.tooth * 0.5, "\(a.cog.teeth) and \(b.cog.teeth) teeth, \(i) \(j)")
            } }
        }
    }

    /// The balance swings evenly to both sides, once around in two seconds, and fits between the heart and the hours.
    @Test func theBalanceSwingsBackAndForth() {
        func swing(_ t: Double) -> Double { GearClock.angles(at: t, second: 0).balance }
        #expect(swing(0.5) > 1.5 && abs(swing(0.5) + swing(1.5)) < 0.0001 && abs(swing(0.7) - swing(2.7)) < 0.0001)
        #expect(Double(-GearClock.balance.y) + GearClock.balanceRadius + 1.9 < GearClock.hours)
    }

    /// The snake under the egg's shell never jumps, lights the scales one after another, and some of it is always in front.
    @Test func theSnakeLightsTheScalesInTurn() {
        #expect(GearClock.scales.count == 108 && abs(GearClock.winding(0) - GearClock.winding(24)) < 0.0001)
        for scale in GearClock.scales { for p in [scale.middle] + scale.rim { #expect(abs(p.y) < 17.5 && hypot(p.x, p.z) < 14.8) } }
        for step in 0..<480 {
            let head = Double(step) * 0.05, now = GearClock.scales.map { GearClock.lit($0, head: head) }, next = GearClock.scales.map { GearClock.lit($0, head: head + 0.05) }
            #expect(zip(now, next).allSatisfy { abs($0 - $1) < 0.1 }, "\(head)")
            #expect((4...60).contains(now.filter { $0 > 0.2 }.count) && now.max()! > 0.6 && now.max()! <= 1, "\(head)")
        }
        // The scale the head is under is brighter than those it left, and those ahead are dark.
        func brightest(_ column: Double) -> Double { GearClock.scales.filter { abs($0.column - column) < 0.3 }.map { GearClock.lit($0, head: 11) }.max()! }
        #expect(brightest(10.5) > brightest(7.5) && brightest(7.5) > brightest(4.5) && brightest(4.5) > 0.1)
    }

    /// The outer ring's lit tooth is the second hand.
    @Test func theRingTurnsOnceAMinute() {
        let a = GearClock.angles(at: 5, second: 0), b = GearClock.angles(at: 5, second: 15)
        #expect(abs(a.ring - b.ring - .pi / 2) < 0.0001)
    }

    @Test func everyPictureIsInTheApp() {
        for name in GearPictures.all.map(\.name) + ["poster"] { #expect(GearClock.picture(name) != nil, "\(name)") }
    }

    /// Few enough triangles for a Series 5.
    @Test func theWholeClockIsLightEnough() {
        var triangles = 0, parts = 0
        GearClock(calm: true).scene.rootNode.enumerateHierarchy { node, _ in
            guard let shape = node.geometry else { return }
            parts += 1; triangles += shape.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        print("The clock: \(parts) parts, \(triangles) triangles")
        #expect(parts < 50 && triangles < 40_000)
    }

    @Test func partsAreWholeAndFaceOutward() {
        for wheel in Self.pairs.flatMap({ [$0.0, $0.1] }) {
            let m = GearMesh.helical(wheel), cog = wheel.cog
            #expect(m.points.count < 65_536 && m.points.count == m.normals.count && m.triangles.count % 3 == 0)
            #expect(m.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 })
            // The outermost points are teeth: their sides must not face the axle.
            #expect(zip(m.points, m.normals).allSatisfy { p, n in hypot(Double(p.x), Double(p.y)) <= cog.radius || p.x * n.x + p.y * n.y > -1 })
        }
        let shapes = [GearMesh.hoop(20, wide: 2, thick: 3, tint: .one), .pivots(at: 20, tint: .one), .worm(long: 60, pitch: 12, tint: .one), .claws(5, [(20, 0), (22, 8), (12, 16)], wide: 4, tint: .one), .star(5), .hours(56, tint: .one), .sword(.hour, reach: 50), .sword(.minute, reach: 70), .balance(15, tint: .one), .turned([(0, -5), (5, 0), (0, 5)])]
        for m in shapes { #expect(m.points.count == m.uvs.count && m.points.count < 65_536 && m.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 }) }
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

    /// Worn with the crown on the left, the screen is turned half way round but the motion sensor isn't (Kel, 2026-12-31).
    @Test func theViewFollowsTheScreenWhenTheCrownIsOnTheLeft() {
        let seen = SIMD2(-0.3, 0.2)
        #expect(EyeGuess.onScreen(seen, crownOnLeft: false) == seen)
        #expect(EyeGuess.onScreen(seen, crownOnLeft: true) == SIMD2(0.3, -0.2))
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
        let ball = GearClock.corner(GearClock.ball)
        for seed in 0..<80 {
            var dice = Dice(state: UInt64(seed))
            let a = GearClock.angles(at: Double(seed) * 0.37, second: Double(seed % 60)), turned = [a.ring, a.right, a.second, a.left, a.side, a.low, a.great]
            let bolt = Lightning(GearClock.paths, turned: turned, from: ball, ways: GearClock.ways, heart: GearClock.heart, using: &dice)
            #expect(simd_distance(bolt.world(bolt.arcs[0].points[0], turned), ball) < 0.01)
            for arc in bolt.arcs {
                let line = arc.points.map { bolt.world($0, turned) }
                #expect(zip(line, line.dropFirst()).allSatisfy { simd_distance($0, $1) < 9 }, "strike \(seed)")
                #expect(zip(arc.points, arc.points.dropFirst()).allSatisfy { $0.time <= $1.time })
                if !arc.isBranch { #expect(simd_distance(line[line.count - 1], GearClock.heart) < 14) }
            }
            let trunks = bolt.arcs.filter { !$0.isBranch }
            splits.insert(trunks.count); branches.insert(bolt.arcs.count - trunks.count)
            if trunks.contains(where: { $0.points.contains { bolt.world($0, turned).z < -60 } }) { wentThrough += 1 }
            #expect(bolt.arcs.count <= 44)
            var glow = Glow(eye: [0, 0, 800])
            #expect(bolt.draw(into: &glow, grown: 1, after: 0.05, turned: turned) != nil)
        }
        #expect(splits == [1, 2, 3] && branches.count > 8 && (16...72).contains(wentThrough), "\(splits) \(branches.count) \(wentThrough)")
    }
}

private extension SIMD3<Float> { static var one: SIMD3<Float> { SIMD3(repeating: 1) } }
