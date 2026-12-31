import CoreMotion
import os
import SceneKit
import SwiftUI

/// The dwarven clock in 3D, much larger than the watch: the glass is a window into it, and tilting the wrist looks further in.
/// The toothed ring turns once a minute and drives a piece in each corner: a gyro, a ball of lightning, a dragon's egg and a burning
/// cog. SceneKit asks for each frame on its own thread, so what the screen sets is behind a lock.
nonisolated final class GearClock: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    // MARK: Where everything stands

    private static func tint(_ k: Float) -> SIMD3<Float> { SIMD3(repeating: k) }
    /// One tooth passes every 1.25 seconds. The corner wheels sit where the flat clock had them.
    static let ring = GearWheel(cog: Cog(center: .zero, radius: 102.8 * 48 / 66, teeth: 48), thick: 10, twist: 0.1, level: -13, spokes: 0, sweep: 0, band: 5.5, tint: tint(0.58))
    /// Top left, top right, bottom left, bottom right.
    static let corners = [127.2, 52.8, 232.8, 307.2].map { a in
        let cog = ring.cog.meshed(teeth: 18, degrees: a), burning = a > 300
        return GearWheel(cog: cog, thick: 10, twist: GearMesh.twist(meshing: ring.cog, twisted: ring.twist, with: cog), level: -13, spokes: burning ? 5 : 0, sweep: 0.7, band: burning ? nil : 3, tint: burning ? tint(2) : SIMD3(1.75, 1.65, 1.45))
    }
    /// Two small wheels that help turn the gyro.
    static let helpers = [(14.0, 8), (222, 10)].map { corners[0].driving(teeth: $0.1, degrees: $0.0, spokes: $0.1 > 8 ? 4 : 3, sweep: 0.4) }
    /// The works in the middle, each driven by the one before it.
    static let second = GearWheel(cog: Cog(center: CGPoint(x: 6, y: 47), radius: 36, teeth: 18), thick: 14, twist: 0.35, level: -44, spokes: 5, sweep: 0.5, tint: tint(0.34))
    static let left = second.driving(teeth: 14, degrees: 215, spokes: 5, sweep: -0.5), right = second.driving(teeth: 12, degrees: -28, spokes: 4, sweep: -0.5)
    static let low = left.driving(teeth: 20, degrees: -72, spokes: 6, sweep: 0.5), side = right.driving(teeth: 14, degrees: -100, spokes: 5, sweep: 0.5)
    /// The great wheel at the back and those it drives, wider than the glass: tilt the wrist to see all of them.
    static let great = GearWheel(cog: Cog(center: CGPoint(x: -20, y: -14), radius: 128, teeth: 40), thick: 18, twist: 0.12, level: -92, spokes: 7, sweep: 0.4, tint: tint(0.18))
    static let far = [great.driving(teeth: 22, degrees: 35, spokes: 6, sweep: -0.5), great.driving(teeth: 16, degrees: 130, spokes: 5, sweep: -0.5), great.driving(teeth: 18, degrees: -60, spokes: 5, sweep: -0.5)]
    static let heart = SIMD3<Float>(0, 3, -24)
    static let hours = 56.0, heartSize = 47.0
    /// The balance wheel swings below the heart, inside the hours.
    static let balance = SIMD3<Float>(0, -36, -13), balanceRadius = 15.5
    static func corner(_ i: Int) -> SIMD3<Float> { SIMD3(Float(corners[i].cog.center.x), Float(corners[i].cog.center.y), Float(corners[i].level)) }
    static let gyro = 0, ball = 1, egg = 2, burning = 3

    /// The wheels lightning crosses, and the ways it may take from the ball to the heart.
    static let paths = [ring, right, second, left, side, low, great]
    static let ways = [[0], [0, 3], [1, 2], [1], [0, 4], [6, 2], [0, 6], [1, 4], [6], [0, 5]]

    struct Angles { var ring, second, left, right, low, side, great: Double, corners: [Double], helpers: [Double], far: [Double], worm: Double, balance: Double }
    /// Every wheel's angle, `t` seconds in and at `second` seconds past the minute. Each follows from the one that drives it.
    static func angles(at t: Double, second s: Double) -> Angles {
        let ring = .pi / 2 - s / 60 * 2 * .pi, turn = t * 0.2, left = Self.left.cog.angle(drivenBy: second.cog, at: turn), right = Self.right.cog.angle(drivenBy: second.cog, at: turn), great = -t * 0.05
        let corners = corners.map { $0.cog.angle(drivenBy: Self.ring.cog, at: ring) }
        return Angles(ring: ring, second: turn, left: left, right: right, low: low.cog.angle(drivenBy: Self.left.cog, at: left), side: side.cog.angle(drivenBy: Self.right.cog, at: right), great: great,
                      corners: corners, helpers: helpers.map { $0.cog.angle(drivenBy: Self.corners[0].cog, at: corners[0]) }, far: far.map { $0.cog.angle(drivenBy: Self.great.cog, at: great) }, worm: (turn - .pi / 2) * Double(second.cog.teeth), balance: sin(t * .pi) * 1.9)
    }

    // MARK: What the screen sets and asks

    struct Input: Equatable { var size = CGSize(width: 184, height: 224), bpm: Double?, shift = 0.0, energy = 0.5, overdue = false, crownOnLeft = false }
    private struct Shared { var input = Input(), rests = true, drawn = 0, steady = 0, shown = 0.0, last = 0.0, frames = 0, time = 0.0, slowest = 0.0 }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    var input: Input { get { shared.withLock { $0.input } } set { shared.withLock { $0.input = newValue } } }
    /// Whether it really shows: several frames came right after each other. The first time takes the watch seconds, and a picture stands in
    /// for it until then.
    var isDrawn: Bool { shared.withLock { $0.steady > 5 || $0.drawn > 60 } }
    /// How well it has run since the app started.
    var pace: String? { shared.withLock { $0.time > 1 ? "\(Int((Double($0.frames) / $0.time).rounded())) fps · slowest \(Int($0.slowest * 1000)) ms" : nil } }

    /// Stops the motion sensor while nothing shows.
    var rests: Bool {
        get { shared.withLock { $0.rests } }
        set {
            shared.withLock { $0.rests = newValue; if newValue { $0.last = 0 } }
            guard motion.isDeviceMotionAvailable, !calm, motion.isDeviceMotionActive == newValue else { return }
            if newValue { motion.stopDeviceMotionUpdates() } else { motion.deviceMotionUpdateInterval = 1 / 60; motion.startDeviceMotionUpdates() }
        }
    }

    /// Kept once built, so coming back to the clock is instant.
    @MainActor private(set) static var kept: GearClock?
    /// Seconds until it was first drawn, for More.
    @MainActor static var opened: Double?
    @MainActor private static var building: (calm: Bool, task: Task<GearClock, Never>)?
    @MainActor static func load(calm: Bool) async -> GearClock {
        if let kept, kept.calm == calm { return kept }
        // Asked twice while it's being built, both get the same one.
        let build = building?.calm == calm ? building!.task : Task.detached(priority: .userInitiated) { GearClock(calm: calm) }
        building = (calm, build)
        let made = await build.value
        kept = made; building = nil
        return made
    }

    let scene = SCNScene(), camera = SCNNode()
    /// Reduce Motion: no tilt and no lightning.
    let calm: Bool
    private let motion = CMMotionManager()
    private var nodes: [String: SCNNode] = [:]
    private let spark = SCNLight(), sparkNode = SCNNode(), under = SCNLight(), glowNode = SCNNode(), glowSkin = SCNMaterial()
    private var eyes = EyeGuess(), seen = SIMD2<Double>(0, 0), before: Double?, clock = 0.0, beats = 0.0, frame = 0, strike: Lightning?, lands = 2.12, late = 0.0, wasOverdue = false

    init(calm: Bool) {
        self.calm = calm
        super.init()
        build()
    }

    // MARK: Each frame

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        shared.withLock { s in
            s.drawn += 1
            if s.steady <= 5 { s.steady = now - s.shown < 0.12 ? s.steady + 1 : 0 }
            s.shown = now
        }
    }

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        #if DEBUG
        // `-clockSlow`: a first frame as slow as a Series 5's, to check that every button works meanwhile.
        if ProcessInfo.processInfo.arguments.contains("-clockSlow"), shared.withLock({ $0.drawn }) == 0 { Thread.sleep(forTimeInterval: 10) }
        #endif
        let input = shared.withLock { s in
            // The first frames prepare the graphics; they say nothing about how it runs.
            if s.last > 0, s.drawn > 30 { s.slowest = max(s.slowest, time - s.last); s.frames += 1; s.time += time - s.last }
            s.last = time
            return s.input
        }
        let dt = min(0.1, max(0, time - (before ?? time))), bpm = input.bpm ?? 60
        before = time; clock += dt; beats += dt * bpm / 60; frame += 1
        // If the watch can't keep up for a few seconds, it does without the wheels at the edges.
        late = dt > 0.055 ? late + dt : max(0, late - dt * 2)
        if late > 4 { for i in 0..<3 { nodes["far\(i)"]?.isHidden = true } }
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }

        look(dt, crownOnLeft: input.crownOnLeft)
        let eye = SIMD3(seen.x * Self.away, seen.y * Self.away, Self.away)
        camera.simdPosition = SIMD3<Float>(eye)
        camera.camera?.projectionTransform = EyeGuess.window(CGSize(width: 184, height: 184 * input.size.height / max(1, input.size.width)), eye: eye)

        let hands = Movement.hands(Date.now.addingTimeInterval(input.shift)), a = Self.angles(at: clock, second: hands.second / (2 * .pi) * 60)
        func turn(_ name: String, _ angle: Double) { nodes[name]?.eulerAngles.z = Float(angle.remainder(dividingBy: 2 * .pi)) }
        for (name, angle) in [("ring", a.ring), ("second", a.second), ("left", a.left), ("right", a.right), ("low", a.low), ("side", a.side), ("great", a.great), ("hour", -hands.hour), ("minute", -hands.minute), ("balance", a.balance)] { turn(name, angle) }
        for i in 0..<4 { turn("corner\(i)", a.corners[i]) }
        for i in 0..<2 { turn("helper\(i)", a.helpers[i]) }
        for i in 0..<3 { turn("far\(i)", a.far[i]) }
        nodes["worm"]?.eulerAngles.x = Float(a.worm.remainder(dividingBy: 2 * .pi))
        // The gyro: the ring turns its outer hoop, and the pinions on each axle turn the next one in.
        nodes["middle hoop"]?.eulerAngles.x = Float((clock * 0.9).remainder(dividingBy: 2 * .pi)); nodes["inner hoop"]?.eulerAngles.y = Float((clock * 0.9 + 0.8).remainder(dividingBy: 2 * .pi))
        nodes["star"]?.eulerAngles = SCNVector3(clock * 0.7, clock * 0.9, 0)
        nodes["orb"]?.eulerAngles = SCNVector3(0.4, (clock * 1.6).remainder(dividingBy: 2 * .pi), 0)
        nodes["egg"]?.eulerAngles = SCNVector3(0.45 + 0.05 * sin(clock * 0.9), (clock * 0.25).remainder(dividingBy: 2 * .pi), 0.12 * sin(clock * 0.7))

        let beat = HeartRate.glow(at: beats, bpm: 60)
        nodes["heart"]?.simdScale = SIMD3(repeating: Float(1 + 0.09 * beat))
        light("heart flesh", 0.55 + 0.6 * beat)
        light("egg", (0.12 + 0.5 * input.energy) * (0.85 + 0.15 * sin(clock * 1.7)))
        light("star", 2.2)
        if input.overdue != wasOverdue { wasOverdue = input.overdue; nodes["star"]?.geometry?.firstMaterial?.emission.contents = Self.picture(input.overdue ? "heart-fire" : "star") }
        under.intensity = 600 + 900 * beat
        under.color = UIColor(red: 0.25 + 0.75 * beat, green: 0.9 - 0.7 * beat, blue: 0.85 - 0.73 * beat, alpha: 1)
        if frame % 2 == 0 || glowNode.geometry == nil { shine(beat, a, hands.second, bpm, input, SIMD3<Float>(eye)) }
    }

    private func light(_ name: String, _ intensity: Double) { nodes[name]?.geometry?.firstMaterial?.emission.intensity = intensity }

    /// How far the eyes are from the glass. Nearer than real eyes (about 1,900 points), for a little more perspective.
    static let away = 800.0

    private func look(_ dt: Double, crownOnLeft: Bool) {
        var to = SIMD2<Double>(0, 0)
        if let r = motion.deviceMotion?.attitude.rotationMatrix {
            to = EyeGuess.onScreen(eyes.look(simd_double3x3(rows: [SIMD3(r.m11, r.m12, r.m13), SIMD3(r.m21, r.m22, r.m23), SIMD3(r.m31, r.m32, r.m33)]), after: dt), crownOnLeft: crownOnLeft)
        } else if !calm, !motion.isDeviceMotionAvailable {
            to = Self.pose ?? SIMD2(0.42 * sin(clock * 0.8), 0.3 * sin(clock * 0.57))   // The simulator has no wrist: sway instead.
        }
        // Stronger than life: the watch dims when it's turned far, so a small turn must show a lot.
        to *= motion.isDeviceMotionAvailable ? 1.7 : 1
        let most = 0.85, long = simd_length(to)
        if long > most { to *= most / long }
        seen += (to - seen) * min(1, dt * 14)
    }

    /// `-gearTilt 0.4,0.2` holds the simulator's view still, for pictures. Put a space before a minus.
    private static let pose: SIMD2<Double>? = {
        guard let p = UserDefaults.standard.string(forKey: "gearTilt")?.split(separator: ",").compactMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), p.count == 2 else { return nil }
        return SIMD2(p[0], p[1])
    }()

    /// `-gearPoster`: no hands, words or bolts, to take the picture that stands in until the first frame.
    static let isPosing: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-gearPoster")
        #else
        false
        #endif
    }()

    // MARK: Light

    /// Everything made of light: the fires behind the works, the second hand, the star, the ball, the flames and the lightning.
    private func shine(_ beat: Double, _ a: Angles, _ second: Double, _ bpm: Double, _ input: Input, _ eye: SIMD3<Float>) {
        var glow = Glow(eye: eye)
        let b = Float(beat), t = clock
        glow.spot(SIMD3(0, 0, -138), 210, SIMD3(0.05, 0.42, 0.42) * (1 - 0.8 * b))
        glow.spot(SIMD3(0, 0, -137), 230, SIMD3(0.95, 0.06, 0.05) * (0.06 + 0.7 * b))
        glow.spot(Self.heart + SIMD3(0, 0, 4), 34, SIMD3(0.8, 0.1, 0.05) * (0.15 + 0.5 * b))
        let tick = GearMesh.at(Self.ring.cog.radius, .pi / 2 - second, Self.ring.face + 3)
        glow.spot(tick, 8, SIMD3(0.2, 0.95, 0.85)); glow.spot(tick, 3, SIMD3(0.9, 1, 1))

        // The star shines past the hoops around it, with rays that slowly turn.
        let star = Self.corner(Self.gyro), twinkle = Float(0.88 + 0.12 * sin(t * 3.1)), color = input.overdue ? SIMD3<Float>(1, 0.22, 0.1) : SIMD3(1, 0.8, 0.42), near = star + SIMD3(0, 0, 9)
        glow.spot(star, 27, color * 0.75 * twinkle); glow.spot(near, 13, color * twinkle); glow.spot(near, 6.5, SIMD3(1, 0.95, 0.85) * twinkle)
        for i in 0..<4 {
            let ray = GearMesh.at((i % 2 == 0 ? 17 : 11) * Double(twinkle), t * 0.25 + Double(i) * .pi / 4, 0)
            glow.strip([near - ray, near - ray * 0.4, near, near + ray * 0.4, near + ray], .flame) { k in ([0.1, 0.8, 1.7, 0.8, 0.1][k], (color * 0.6 + SIMD3(repeating: 0.4)) * [0, 0.55, 1, 0.55, 0][k]) }
        }

        // The balance spring: its inner end turns with the wheel, its outer end is held, so it coils and opens.
        glow.strip((0...80).map { i in
            let k = Double(i) / 80
            return Self.balance + GearMesh.at(3 + 9.4 * k + 0.5 * a.balance * sin(k * .pi), -k * 4.5 * 2 * .pi + a.balance * (1 - k), 2.4)
        }, .bolt) { _ in (0.95, SIMD3(0.55, 0.85, 0.85)) }

        let egg = Self.corner(Self.egg), fire = Float(0.12 + 0.4 * input.energy)
        glow.spot(egg + SIMD3(0, 0, -6), 27, SIMD3(1, 0.35, 0.06) * fire)
        for i in 0..<6 {
            // Embers that rise from it.
            let k = (t * 0.35 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1), x = 9 * sin(Double(i) * 2.4 + k * 3)
            glow.spot(egg + SIMD3(Float(x), Float(-6 + 34 * k), 14), 1.5, SIMD3(1, 0.5, 0.12) * Float(sin(k * .pi)))
        }
        serpent(&glow, t)
        flames(&glow, t, a.corners[Self.burning])

        // The ball of lightning: threads that lick out from its core, wilder as it gathers a strike.
        let ball = Self.corner(Self.ball) + SIMD3(0, 0, 3), past = (beats - lands) * 60 / bpm, grown = 1 + past / 0.6, gathers = Float(max(0, min(1, 1 - abs(past + 0.6) * 1.6)))
        glow.spot(ball, 25, SIMD3(0.08, 0.4, 0.6) * (0.75 + 0.6 * gathers)); glow.spot(ball, 11, SIMD3(0.5, 0.85, 1) * (0.7 + 0.3 * gathers))
        for i in 0..<7 {
            let turn = t * (0.5 + 0.13 * Double(i)) + Double(i) * 0.9, lift = sin(t * 0.8 + Double(i) * 1.9), out = SIMD3(Float(cos(turn) * cos(lift)), Float(sin(turn) * cos(lift)), Float(abs(sin(lift))))
            var line: [SIMD3<Float>] = []
            for k in 0...6 {
                let r = 5 + Float(k) * (1.9 + 0.9 * gathers), loose = Float(k) * 0.32
                line.append(ball + out * r + SIMD3(.random(in: -loose...loose), .random(in: -loose...loose), .random(in: -loose...loose)))
            }
            glow.strip(line, .bolt) { (1.7 - 0.17 * Float($0), SIMD3(repeating: 0.95 - 0.08 * Float($0))) }
        }

        // Every few beats a bolt leaves the ball, reaches the heart as it beats, then flashes twice and is gone.
        if past > Lightning.fades { strike = nil; lands = beats.rounded(.down) + Double(Int.random(in: 2...5)) + 0.12 }
        let turned = [a.ring, a.right, a.second, a.left, a.side, a.low, a.great]
        // Between strikes the bolt's light rests in the ball. It's never off: SceneKit would prepare the graphics again without it.
        var shines = ball + SIMD3(0, 0, 12), power = Double.random(in: 350...550), reach = 60.0
        if !calm, grown > 0, past <= Lightning.fades {
            if strike == nil { var dice = SystemRandomNumberGenerator(); strike = Lightning(Self.paths, turned: turned, from: ball, ways: Self.ways, heart: Self.heart, using: &dice) }
            if let head = strike?.draw(into: &glow, grown: grown, after: past, turned: turned) {
                let flash = Lightning.glow(after: past)
                shines = head + SIMD3(0, 0, 14); reach = 60 + 110 * flash; power = past > 0 ? 50 + 2600 * flash : .random(in: 700...1700)
            }
        }
        sparkNode.simdPosition = shines; spark.attenuationEndDistance = reach; spark.intensity = power
        let shape = glow.geometry
        shape.firstMaterial = glowSkin
        glowNode.geometry = shape
    }

    /// The egg's outline, from its foot (0) to its top (1).
    static func shell(_ k: Double) -> (r: Double, y: Double) { let v = k * .pi; return (13.5 * sin(v) * (1 + 0.16 * cos(v)), -17 * cos(v)) }

    /// One of the egg's scales: its column and row, its middle and its outline just above the shell, in the egg's own space. They lie
    /// where GearPictures.scales draws them, 12 around and 11 high, a little smaller so the dark between them stays.
    struct Scale { let column: Double, row: Double, middle: SIMD3<Float>, rim: [SIMD3<Float>] }
    static let scales: [Scale] = (2...10).flatMap { row in (0..<12).map { i in
        let column = Double(i) + (row % 2 == 0 ? 0.5 : 1), shape = [(0, -0.9), (0.32, -0.45), (0.478, 0.1), (0.26, 0.4), (-0.26, 0.4), (-0.478, 0.1), (-0.32, -0.45)]
        func on(_ x: Double, _ y: Double) -> SIMD3<Float> {
            let s = shell(1 - (Double(row) - 0.2 + (y + 0.2) * 0.9) / 11), a = (column + x * 0.9) / 12 * 2 * .pi, p = SIMD3(Float(s.r * sin(a)), Float(s.y), Float(s.r * cos(a)))
            return p + simd_normalize(p) * 0.45
        }
        return Scale(column: column, row: Double(row), middle: on(0, -0.2), rim: shape.map { on($0.0, $0.1) })
    } }

    /// The row where the snake under the shell is at each column: it winds up and down, and comes back to where it was after two turns.
    static func winding(_ column: Double) -> Double { let k = column / 24 * 2 * .pi; return 6 + 1.4 * sin(3 * k) + 0.8 * sin(k) }
    /// How long the snake is and how far it goes each second, in columns.
    static let snake = (long: 10.0, speed: 0.8)
    /// How strongly a scale is lit with the snake's head at column `head`: it comes up as the head slides under it, then slowly fades.
    static func lit(_ scale: Scale, head: Double) -> Double {
        [0.0, 12].map { turn in
            let at = scale.column + turn, past = 24 * ((head - at + 1) / 24 - ((head - at + 1) / 24).rounded(.down)) - 1
            guard past < snake.long else { return 0 }
            let come = min(1, (past + 1) / 1.2), aside = (scale.row - winding(at)) / 0.95
            return come * come * (3 - 2 * come) * pow(1 - max(0, past) / snake.long, 1.2) * exp(-aside * aside)
        }.max()!
    }

    /// A snake of fire gliding under the shell: the scales over it light up one after another and fade behind it.
    private func serpent(_ glow: inout Glow, _ t: Double) {
        guard let turn = nodes["egg"]?.simdTransform else { return }
        func world(_ p: SIMD3<Float>) -> SIMD3<Float> { let q = turn * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
        for scale in Self.scales {
            let b = Float(Self.lit(scale, head: t * Self.snake.speed))
            // Bright in the middle and deep red at the edges, as light through a shell.
            if b > 0.03 { glow.pane(world(scale.middle), scale.rim.map(world), SIMD3(1, 0.52, 0.1) * b, SIMD3(0.95, 0.26, 0.02) * b) }
        }
    }

    /// Faint purple fire that clings to the burning cog's teeth and turns with it, bending back as it's carried around.
    private func flames(_ glow: inout Glow, _ t: Double, _ turned: Double) {
        let wheel = Self.corners[Self.burning], c = Self.corner(Self.burning), count = wheel.cog.teeth
        glow.spot(c + SIMD3(0, 0, -7), 38, SIMD3(0.15, 0.02, 0.3) * Float(0.9 + 0.1 * sin(t * 1.6)))
        for i in 0..<count {
            let a = turned + Double(i) / Double(count) * 2 * .pi, front = i % 3 != 0
            // Each tongue swells and sinks in its own time.
            let swell = 0.5 + 0.5 * sin(t * (0.8 + 0.13 * Double(i % 5)) + Double(i) * 2.4), long = (9 + 6 * abs(sin(Double(i) * 1.7))) * (0.45 + 0.55 * swell)
            var line: [SIMD3<Float>] = []
            for k in 0...5 {
                let s = Double(k) / 5, sway = 0.05 * sin(t * 2.6 + Double(i) * 2.1 - s * 4) * s
                line.append(c + GearMesh.at(wheel.root + 1 + long * s, a - Self.bend * s * s + sway, (front ? 6.2 : -5) + s))
            }
            let bright = Float(0.3 + 0.35 * swell) * (front ? 1 : 0.7)
            glow.strip(line, .flame) { k in
                let s = Float(k) / 5
                return (3.6 * (1 - s) * (0.6 + 1.2 * s) + 0.3, (SIMD3(0.55, 0.14, 1) * (1 - s) + SIMD3(0.2, 0.01, 0.5) * s) * bright * (1 - s * s * 0.8))
            }
        }
        for i in 0..<4 {
            let k = (t * 0.22 + Double(i) * 0.29).truncatingRemainder(dividingBy: 1), a = turned + Double(i) * 1.7 - Self.bend * k
            glow.spot(c + GearMesh.at(wheel.root + 14 * k, a, 8), 1.2, SIMD3(0.4, 0.15, 0.7) * Float(sin(k * .pi)))
        }
    }
    /// The burning cog turns left (the ring turns right), so its flames trail to the right.
    private static let bend = 0.3

    // MARK: Building it

    /// All metal and stone share one kind of material, always with a picture and a picture of its fire: each other kind would make the
    /// watch prepare its graphics again, which is most of the wait the first time.
    private func skin(_ picture: String, fire: String = "none", shine: Double = 0.3, metal: Double = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased; m.metalness.contents = metal; m.roughness.contents = shine
        m.diffuse.contents = Self.picture(picture); m.emission.contents = Self.picture(fire)
        return m
    }

    @discardableResult private func add(_ name: String, _ mesh: GearMesh, _ skin: SCNMaterial, at p: SIMD3<Float> = .zero, to parent: SCNNode? = nil) -> SCNNode {
        let node = SCNNode(geometry: mesh.geometry)
        node.geometry?.firstMaterial = skin
        node.simdPosition = p
        (parent ?? scene.rootNode).addChildNode(node)
        nodes[name] = node
        return node
    }

    @discardableResult private func add(_ name: String, _ wheel: GearWheel, _ skin: SCNMaterial) -> SCNNode {
        add(name, GearMesh.helical(wheel), skin, at: SIMD3(Float(wheel.cog.center.x), Float(wheel.cog.center.y), Float(wheel.level)))
    }

    private func build() {
        let root = scene.rootNode, brass = skin("brass"), dull = skin("brass", shine: 0.6), tint = Self.tint
        scene.background.contents = UIColor.black
        scene.lightingEnvironment.contents = Self.picture("room")
        scene.lightingEnvironment.intensity = 2.4
        camera.camera = SCNCamera()
        root.addChildNode(camera)

        add("back", GearMesh.plate(620, tint: tint(0.1)), dull, at: SIMD3(0, 0, -145))
        add("great", Self.great, skin("great", fire: "great-runes", shine: 0.6))
        for (i, wheel) in Self.far.enumerated() { add("far\(i)", wheel, dull) }
        for (i, wheel) in Self.helpers.enumerated() { add("helper\(i)", wheel, brass) }
        add("second", Self.second, skin("second", fire: "second-runes", shine: 0.45))
        for (name, wheel) in [("left", Self.left), ("right", Self.right), ("low", Self.low), ("side", Self.side)] { add(name, wheel, dull) }
        // The worm lies on top of the second wheel, which turns it.
        let second = Self.second.cog
        add("worm", GearMesh.worm(long: 62, pitch: 2 * .pi * second.radius / Double(second.teeth), tint: tint(0.6)), brass, at: SIMD3(Float(second.center.x), Float(second.center.y + second.radius + 5.6), Float(Self.second.level)))
        add("ring", Self.ring, skin("ring", fire: "ring-runes"))

        let silver = SIMD3<Float>(2, 2.8, 5.4)   // Over brass, this comes out silver.
        // The four corners, brighter than the rest because they can be pressed.
        let hoop = add("corner0", Self.corners[Self.gyro], brass)
        let middle = add("middle hoop", GearMesh.hoop(20.5, wide: 2.6, thick: 3.4, tint: silver), brass, to: hoop)
        add("middle pivots", GearMesh.pivots(at: 23.5, tint: tint(1.9)), brass, to: middle)
        let inner = add("inner hoop", GearMesh.hoop(14.5, wide: 2.2, thick: 2.8, tint: silver), brass, to: middle)
        add("inner pivots", GearMesh.pivots(at: 17.5, tint: tint(1.9)), brass, to: inner).eulerAngles.z = .pi / 2
        add("star", GearMesh.star(6.5), skin("star", fire: "star", metal: 0), to: inner)

        let collar = add("corner1", Self.corners[Self.ball], brass)
        add("ball claws", GearMesh.claws(5, [(22.5, -2), (24, 5), (22, 12), (17, 17), (12, 19)], wide: 4.5, tint: SIMD3(1.6, 1.7, 1.9)), brass, to: collar)
        add("orb", GearMesh.turned((0...8).map { let v = (Double($0) / 8 - 0.5) * .pi; return (6.5 * cos(v), 6.5 * sin(v)) }, sides: 14), skin("orb", fire: "orb", metal: 0), at: Self.corner(Self.ball) + SIMD3(0, 0, 3))

        let nest = add("corner2", Self.corners[Self.egg], brass)
        add("egg claws", GearMesh.claws(4, [(22.5, -2), (23, 4), (20, 9), (16, 12)], wide: 5, tint: tint(1.3)), brass, to: nest)
        add("egg", GearMesh.turned((0...12).map { Self.shell(Double($0) / 12) }, sides: 24, tint: tint(0.6)), skin("egg", fire: "egg-fire", shine: 0.35, metal: 0.4), at: Self.corner(Self.egg) + SIMD3(0, 0, 2))

        add("corner3", Self.corners[Self.burning], skin("violet", fire: "violet-runes", shine: 0.22))

        // The heart, a glossy red vessel in a bright silver frame, the hours around it, and the hands nearest the glass.
        let heart = SCNNode(); heart.simdPosition = Self.heart; root.addChildNode(heart); nodes["heart"] = heart
        add("heart flesh", GearMesh.heart(Self.heartSize, thick: 11), skin("heart", fire: "heart-glass", shine: 0.12, metal: 0.1), to: heart)
        add("heart band", GearMesh.band(Self.heartSize, wide: 3, from: -9, to: 3.5, tint: silver), skin("brass", fire: "silver", shine: 0.16), to: heart)
        let balance = add("balance", GearMesh.balance(Self.balanceRadius, tint: SIMD3(3.6, 3.2, 2.4)), brass, at: Self.balance)
        add("balance jewel", GearMesh.turned([(3.4, -1.5), (3.4, 1.4), (2.4, 2.6), (0.01, 3.2)], sides: 12, tint: tint(1.6)), skin("heart", fire: "heart-fire", metal: 0.2), to: balance).eulerAngles.x = .pi / 2
        add("hours", GearMesh.hours(Self.hours, tint: tint(1)), skin("hours", fire: "hours-runes", shine: 0.4), at: SIMD3(0, 0, -6))
        add("hour", GearMesh.sword(.hour, reach: 50), skin("hour-steel", fire: "hour-steel", shine: 0.25, metal: 0.6), at: SIMD3(0, 0, 0)).geometry?.firstMaterial?.emission.intensity = 0.45
        add("minute", GearMesh.sword(.minute, reach: 70), skin("minute-steel", fire: "minute-steel", shine: 0.25, metal: 0.6), at: SIMD3(0, 0, 4)).geometry?.firstMaterial?.emission.intensity = 0.45
        add("pin", GearMesh.turned([(3.6, -1), (3.6, 1), (2.6, 2.4), (0.01, 3)], sides: 12, tint: tint(1.5)), skin("heart", fire: "heart-fire", metal: 0.2), at: SIMD3(0, 0, 6)).eulerAngles.x = .pi / 2

        // Light: a lamp over the left shoulder, the energy below, and the bolt's own.
        let lamp = SCNNode(); lamp.light = SCNLight(); lamp.light?.type = .directional; lamp.light?.intensity = 1500; lamp.light?.color = UIColor(red: 1, green: 0.88, blue: 0.7, alpha: 1)
        lamp.simdPosition = SIMD3(-120, 180, 200); lamp.simdLook(at: SIMD3(0, 0, -20))
        root.addChildNode(lamp)
        under.type = .omni; under.attenuationEndDistance = 170
        let low = SCNNode(); low.light = under; low.simdPosition = SIMD3(0, 0, -62); root.addChildNode(low)
        spark.type = .omni; spark.color = UIColor(red: 0.45, green: 0.95, blue: 1, alpha: 1); spark.attenuationEndDistance = 60; spark.intensity = 400
        sparkNode.light = spark; root.addChildNode(sparkNode)

        glowSkin.lightingModel = .constant; glowSkin.blendMode = .add; glowSkin.isDoubleSided = true; glowSkin.writesToDepthBuffer = false
        glowSkin.diffuse.contents = Self.picture("glow")
        glowNode.renderingOrder = 10
        root.addChildNode(glowNode)
        #if DEBUG
        if Self.isPosing { for name in ["hour", "minute", "pin"] { nodes[name]?.isHidden = true }; lands = 1e9 }
        #endif
    }

    /// The pictures laid over the parts, ready-made in the app: drawing them takes a Series 5 seconds. GearPictures draws them.
    static func picture(_ name: String) -> CGImage? { UIImage(named: "Gears/\(name)")?.cgImage }
}
