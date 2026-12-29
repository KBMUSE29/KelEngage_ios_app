import CoreMotion
import os
import SceneKit
import SwiftUI
import WatchKit

/// A test of 3D for the clock: two helical gears, a heart they drive, lightning along their teeth, and a view that shifts as the
/// wrist tilts. It says how fast it draws, to learn what a Series 5 can carry. Reached from More › Testing.
struct GearLabView: View {
    @Environment(\.isLuminanceReduced) private var wristDown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lab: GearLab?
    @State private var note = ""
    @State private var opened = Date.now
    @State private var awake = 0
    @State private var full: Float?

    private var rests: Bool { wristDown || scenePhase == .background }

    var body: some View {
        GeometryReader { space in
            if let lab {
                SceneView(scene: lab.scene, pointOfView: lab.camera, options: rests ? [] : [.rendersContinuously], preferredFramesPerSecond: rests ? 1 : 30, antialiasingMode: .multisampling2X, delegate: lab)
                    .opacity(wristDown ? 0.5 : 1)
                    .onAppear { lab.size = space.size }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel("Two gears turning a beating heart")
        .overlay(alignment: .bottom) {
            Text(note).font(.system(size: 10, weight: .medium).monospacedDigit()).multilineTextAlignment(.center).foregroundStyle(Forge.pale).shadow(color: .black, radius: 2).padding(.bottom, -14)
        }
        .background(.black)
        .task {
            opened = .now
            lab = await GearLab.load(calm: reduceMotion)
            #if DEBUG
            GearPictures.export()
            if ClockDemo.isOn { return }
            #endif
            await HeartRate.shared.start()
        }
        .task(id: rests) {
            lab?.rests = rests
            guard !rests else { return }
            // Counted over all the time the gears turn, also after the watch has dimmed and woken again.
            let device = WKInterfaceDevice.current()
            device.isBatteryMonitoringEnabled = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let lab, !Task.isCancelled else { continue }
                lab.rests = false
                #if DEBUG
                lab.bpm = ClockDemo.bpm ?? HeartRate.shared.bpm(at: .now)
                #else
                lab.bpm = HeartRate.shared.bpm(at: .now)
                #endif
                awake += 1
                if full == nil, device.batteryLevel > 0 { full = device.batteryLevel }
                let pace = lab.pace(), opens = lab.firstFrame.map { String(format: "opened in %.1f s", max(0, $0.timeIntervalSince(opened))) }
                let used = full.map { "battery \(Int((device.batteryLevel * 100).rounded()))%, used \(Int((($0 - device.batteryLevel) * 100).rounded()))% in \(awake / 60):" + String(format: "%02d", awake % 60) }
                note = "\(pace.frames) fps · slowest \(pace.slowest) ms\n" + ((awake < 8 ? opens : used) ?? "")
            }
        }
        .onDisappear {
            lab?.rests = true
            HeartRate.shared.stop()
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
        }
    }
}

/// The scene. SceneKit asks it for each frame on its own thread, so what the screen sets is behind a lock.
nonisolated final class GearLab: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    /// Behind the heart, and the smaller wheel that drives it.
    static let great = GearWheel(cog: Cog(center: CGPoint(x: 0, y: 24), radius: 57, teeth: 28), thick: 16, twist: 0.3, level: -22, spokes: 6, sweep: 0.5)
    static let pinion = { let cog = great.cog.meshed(teeth: 16, degrees: -62); return GearWheel(cog: cog, thick: 16, twist: GearMesh.twist(meshing: great.cog, twisted: great.twist, with: cog), level: -22, spokes: 5, sweep: -0.5) }()
    /// Slow and dark, far behind them.
    static let slow = GearWheel(cog: Cog(center: CGPoint(x: -34, y: -46), radius: 62, teeth: 30), thick: 9, twist: 0.12, level: -46, spokes: 7, sweep: 0.3)
    static let heart = SIMD3<Float>(0, 24, -2)
    /// Without a measured heart rate the test still beats, at a resting pace.
    static let resting = 60.0

    private struct Shared { var size = CGSize(width: 184, height: 224), bpm: Double?, frames = 0, slowest = 0.0, since = 0.0, last = 0.0, rests = false, first: Date? }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    var size: CGSize { get { shared.withLock { $0.size } } set { shared.withLock { $0.size = newValue } } }
    var bpm: Double? { get { shared.withLock { $0.bpm } } set { shared.withLock { $0.bpm = newValue } } }

    /// When it first drew.
    var firstFrame: Date? { shared.withLock { $0.first } }

    let scene = SCNScene(), camera = SCNNode()
    let calm: Bool
    private let motion = CMMotionManager()
    private let greatNode = SCNNode(), pinionNode = SCNNode(), deepNode = SCNNode(), heartNode = SCNNode(), boltNode = SCNNode()
    private let spark = SCNLight(), sparkNode = SCNNode(), under = SCNLight(), teal = SCNNode(), red = SCNNode()
    private let heartSkin = SCNMaterial(), boltSkin = SCNMaterial()
    private var eyes = EyeGuess(), seen = SIMD2<Double>(0, 0), before: Double?, clock = 0.0, beats = 0.0, frame = 0, strike: Lightning?, lands = 2.12

    /// Stops the motion sensor while nothing shows.
    var rests: Bool {
        get { shared.withLock { $0.rests } }
        set {
            shared.withLock { $0.rests = newValue; if newValue { $0.last = 0 } }
            guard motion.isDeviceMotionAvailable, !calm, motion.isDeviceMotionActive == newValue else { return }
            if newValue { motion.stopDeviceMotionUpdates() } else { motion.deviceMotionUpdateInterval = 1 / 60; motion.startDeviceMotionUpdates() }
        }
    }

    /// Frames in the last second or so, and the longest wait for one in milliseconds.
    func pace() -> (frames: Int, slowest: Int) {
        shared.withLock { s in
            let time = s.last - s.since, found = (time > 0 ? Int((Double(s.frames) / time).rounded()) : 0, Int(s.slowest * 1000))
            s.frames = 0; s.slowest = 0; s.since = s.last
            return found
        }
    }

    /// Kept once built, so the page opens at once the next time.
    @MainActor private static var kept: GearLab?
    @MainActor static func load(calm: Bool) async -> GearLab {
        if let kept, kept.calm == calm { return kept }
        let made = await Task.detached(priority: .userInitiated) { GearLab(calm: calm) }.value
        kept = made
        return made
    }

    init(calm: Bool) {
        self.calm = calm
        super.init()
        build()
    }

    // MARK: Each frame

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let (size, bpm) = shared.withLock { s in
            if s.last > 0 { s.slowest = max(s.slowest, time - s.last); s.frames += 1 } else { s.since = time; s.frames = 0 }
            s.last = time
            if s.first == nil { s.first = .now }
            return (s.size, s.bpm ?? Self.resting)
        }
        let dt = min(0.1, max(0, time - (before ?? time)))
        before = time; clock += dt; beats += dt * bpm / 60; frame += 1
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }

        look(dt)
        camera.simdPosition = SIMD3(Float(seen.x * Self.away), Float(seen.y * Self.away), Float(Self.away))
        camera.camera?.projectionTransform = EyeGuess.window(CGSize(width: 184, height: 184 * size.height / max(1, size.width)), eye: SIMD3(seen.x * Self.away, seen.y * Self.away, Self.away))

        let great = clock * 0.22, pinion = Self.pinion.cog.angle(drivenBy: Self.great.cog, at: great), slow = -clock * 0.07
        greatNode.eulerAngles.z = Float(great.remainder(dividingBy: 2 * .pi)); pinionNode.eulerAngles.z = Float(pinion.remainder(dividingBy: 2 * .pi)); deepNode.eulerAngles.z = Float(slow)

        let beat = HeartRate.glow(at: beats, bpm: 60)
        heartNode.simdScale = SIMD3(repeating: Float(1 + 0.09 * beat))
        heartSkin.emission.intensity = 0.25 + 0.95 * beat
        under.intensity = 500 + 900 * beat
        under.color = UIColor(red: 0.25 + 0.75 * beat, green: 0.9 - 0.7 * beat, blue: 0.85 - 0.73 * beat, alpha: 1)
        teal.opacity = 0.42 * (1 - 0.8 * beat); red.opacity = 0.08 + 0.72 * beat
        strike([pinion, great, slow], bpm)
    }

    /// How far the eyes are from the glass. Nearer than real eyes (about 1,900 points), for a little more perspective.
    static let away = 800.0

    private func look(_ dt: Double) {
        var to = SIMD2<Double>(0, 0)
        if let r = motion.deviceMotion?.attitude.rotationMatrix {
            to = eyes.look(simd_double3x3(rows: [SIMD3(r.m11, r.m12, r.m13), SIMD3(r.m21, r.m22, r.m23), SIMD3(r.m31, r.m32, r.m33)]), after: dt)
        } else if !calm, !motion.isDeviceMotionAvailable {
            to = Self.pose ?? SIMD2(0.42 * sin(clock * 0.8), 0.3 * sin(clock * 0.57))   // The simulator has no wrist: sway instead.
        }
        // Stronger than life: the watch dims when it's turned far, so a small turn must show a lot.
        to *= motion.isDeviceMotionAvailable ? 1.7 : 1
        let most = 0.85, long = simd_length(to)
        if long > most { to *= most / long }
        seen += (to - seen) * min(1, dt * 14)
    }

    /// `-gearTilt 0.4,0.2` holds the simulator's view still, for pictures.
    private static let pose: SIMD2<Double>? = {
        guard let p = UserDefaults.standard.string(forKey: "gearTilt")?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 else { return nil }
        return SIMD2(p[0], p[1])
    }()

    // MARK: Lightning

    /// Every few beats a bolt feels its way from the small wheel to the heart and lands as it beats, then flashes twice and is gone.
    private func strike(_ turned: [Double], _ bpm: Double) {
        let grows = 0.6, past = (beats - lands) * 60 / bpm, grown = 1 + past / grows
        if past > Lightning.fades { strike = nil; lands = beats.rounded(.down) + Double(Int.random(in: 2...5)) + 0.12 }
        guard !calm, grown > 0, past <= Lightning.fades else { boltNode.isHidden = true; spark.intensity = 0; return }
        guard frame % 2 == 0 || boltNode.isHidden else { return }
        if strike == nil { var dice = SystemRandomNumberGenerator(); strike = Lightning([Self.pinion, Self.great, Self.slow], turned: turned, heart: Self.heart, using: &dice) }
        guard let shape = strike?.shape(grown: grown, after: past, turned: turned, eye: camera.simdPosition) else { return }
        shape.geometry.firstMaterial = boltSkin
        boltNode.geometry = shape.geometry; boltNode.isHidden = false
        // Its light runs with the tip, then fills the case as it lands.
        let flash = Lightning.glow(after: past)
        sparkNode.simdPosition = shape.head + SIMD3(0, 0, 14)
        spark.attenuationEndDistance = 60 + 110 * flash
        spark.intensity = past > 0 ? 2600 * flash : .random(in: 700...1700)
    }

    // MARK: Building it

    private func build() {
        let root = scene.rootNode
        scene.background.contents = UIColor.black
        scene.lightingEnvironment.contents = Self.picture("room")
        scene.lightingEnvironment.intensity = 2.4
        camera.camera = SCNCamera()
        root.addChildNode(camera)

        // The case: a box sunk into the watch, with the clock's own back plate at the bottom.
        let w = 184.0, h = 224.0, deep = 62.0
        let plate = SCNMaterial(); plate.lightingModel = .lambert; plate.diffuse.contents = Self.picture("plate"); plate.multiply.contents = UIColor(white: 0.75, alpha: 1)
        add(SCNPlane(width: w, height: h), plate, at: SIMD3(0, 0, Float(-deep)))
        let wall = SCNMaterial(); wall.lightingModel = .lambert; wall.isDoubleSided = true
        wall.diffuse.contents = Self.picture("wall")
        for (long, x, y, turn) in [(w, 0.0, h / 2, 0.0), (w, 0, -h / 2, Double.pi), (h, -w / 2, 0, Double.pi / 2), (h, w / 2, 0, -Double.pi / 2)] {
            let holder = SCNNode(), side = SCNNode(geometry: SCNPlane(width: long, height: deep))
            side.geometry?.firstMaterial = wall
            side.eulerAngles.x = .pi / 2
            holder.addChildNode(side)
            holder.simdPosition = SIMD3(Float(x), Float(y), Float(-deep / 2)); holder.eulerAngles.z = Float(turn)
            root.addChildNode(holder)
        }
        for (node, name, z) in [(teal, "energy", -deep + 1), (red, "pulse", -deep + 2)] {
            let glow = SCNMaterial(); glow.lightingModel = .constant; glow.diffuse.contents = Self.picture(name); glow.blendMode = .add; glow.writesToDepthBuffer = false
            node.geometry = SCNPlane(width: 210, height: 210); node.geometry?.firstMaterial = glow; node.simdPosition = SIMD3(0, 10, Float(z))
            root.addChildNode(node)
        }

        // The wheels.
        for (node, wheel, name) in [(greatNode, Self.great, "great"), (pinionNode, Self.pinion, "pinion"), (deepNode, Self.slow, "slow")] {
            let skin = Self.brass()
            skin.diffuse.contents = Self.picture(name)
            if wheel.level > -40 { skin.emission.contents = Self.picture(name + "-runes") }
            node.geometry = GearMesh.helical(wheel).geometry
            node.geometry?.firstMaterial = skin
            node.simdPosition = SIMD3(Float(wheel.cog.center.x), Float(wheel.cog.center.y), Float(wheel.level))
            root.addChildNode(node)
        }
        let jewel = SCNMaterial(); jewel.lightingModel = .physicallyBased; jewel.diffuse.contents = UIColor(red: 1, green: 0.22, blue: 0.14, alpha: 1); jewel.emission.contents = UIColor(red: 0.4, green: 0.05, blue: 0.02, alpha: 1); jewel.roughness.contents = 0.15
        let gem = SCNSphere(radius: 5); gem.segmentCount = 18
        add(gem, jewel, at: SIMD3(Float(Self.pinion.cog.center.x), Float(Self.pinion.cog.center.y), Float(Self.pinion.face + 3)))

        // The heart, in its band, nearest the glass.
        heartSkin.lightingModel = .physicallyBased; heartSkin.diffuse.contents = UIColor(red: 0.55, green: 0.04, blue: 0.03, alpha: 1); heartSkin.roughness.contents = 0.22; heartSkin.metalness.contents = 0.2
        heartSkin.emission.contents = UIColor(red: 0.95, green: 0.16, blue: 0.07, alpha: 1)
        let brass = Self.brass()
        let full = SCNNode(geometry: GearMesh.heart(36, thick: 11).geometry), band = SCNNode(geometry: GearMesh.band(36, wide: 2.6, from: -9, to: 1.5).geometry)
        full.geometry?.firstMaterial = heartSkin; band.geometry?.firstMaterial = brass
        heartNode.addChildNode(full); heartNode.addChildNode(band)
        heartNode.simdPosition = Self.heart
        root.addChildNode(heartNode)

        // Light: a lamp over the left shoulder, the energy below, and the bolt's own.
        let lamp = SCNNode(); lamp.light = SCNLight(); lamp.light?.type = .directional; lamp.light?.intensity = 1500; lamp.light?.color = UIColor(red: 1, green: 0.88, blue: 0.7, alpha: 1)
        lamp.simdPosition = SIMD3(-120, 180, 200); lamp.simdLook(at: SIMD3(0, 0, -20))
        root.addChildNode(lamp)
        let haze = SCNNode(); haze.light = SCNLight(); haze.light?.type = .ambient; haze.light?.intensity = 260; root.addChildNode(haze)   // So the walls in shadow still show.
        under.type = .omni; under.attenuationEndDistance = 130
        let low = SCNNode(); low.light = under; low.simdPosition = SIMD3(0, 0, -40); root.addChildNode(low)
        spark.type = .omni; spark.color = UIColor(red: 0.45, green: 0.95, blue: 1, alpha: 1); spark.attenuationEndDistance = 60; spark.intensity = 0
        sparkNode.light = spark; root.addChildNode(sparkNode)

        boltSkin.lightingModel = .constant; boltSkin.blendMode = .add; boltSkin.isDoubleSided = true; boltSkin.writesToDepthBuffer = false
        boltSkin.diffuse.contents = Self.picture("bolt")
        boltNode.isHidden = true; boltNode.renderingOrder = 10
        root.addChildNode(boltNode)
    }

    private func add(_ shape: SCNGeometry, _ skin: SCNMaterial, at p: SIMD3<Float>) {
        shape.firstMaterial = skin
        let node = SCNNode(geometry: shape)
        node.simdPosition = p
        scene.rootNode.addChildNode(node)
    }

    private static func brass() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased; m.metalness.contents = 1.0; m.roughness.contents = 0.3; m.diffuse.contents = UIColor(red: 0.8, green: 0.56, blue: 0.27, alpha: 1)
        return m
    }

    /// The pictures laid over the parts, ready-made in the app: drawing them takes a Series 5 seconds. GearPictures draws them.
    static func picture(_ name: String) -> CGImage? { UIImage(named: "Gears/\(name)")?.cgImage }
}

#if DEBUG
/// Draws the 3D parts' pictures. After changing one, run the Watch app in the simulator with `-clockDemo -gearLab -gearExport` and
/// copy `gear-*.png` from its Documents folder into Assets.xcassets/Gears.
enum GearPictures {
    static var all: [(name: String, image: CGImage?)] {
        [("plate", ClockParts.shared.all["back"]?.image), ("energy", ClockParts.shared.all["light"]?.image), ("pulse", ClockParts.shared.all["heart"]?.image),
         ("room", draw(CGSize(width: 128, height: 64)) { g, size in
             g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Color(white: 0.5), Color(red: 0.62, green: 0.42, blue: 0.24), Color(red: 0.1, green: 0.06, blue: 0.04), .black]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
             for x in [14.0, 50, 84, 112] { g.fill(Path(ellipseIn: CGRect(x: x, y: 12, width: 14, height: 18)), with: .color(Color(red: 1, green: 0.93, blue: 0.8))) }
         }),
         ("wall", draw(CGSize(width: 64, height: 32)) { g, size in
             g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Forge.brass, Forge.bronze, Forge.shadow, .black]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
             for x in stride(from: 4.0, to: 64, by: 8) { g.fill(Forge.circle(1.4, at: CGPoint(x: x, y: 5)), with: .color(Forge.shadow)); g.fill(Forge.circle(0.9, at: CGPoint(x: x - 0.2, y: 4.7)), with: .color(Forge.pale)) }
         }),
         ("bolt", draw(CGSize(width: 32, height: 4)) { g, size in
             let glow = Color(red: 0.05, green: 0.26, blue: 0.42), hot = Color(red: 0.45, green: 0.9, blue: 1)
             g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(stops: [(0, Color.black), (0.28, glow), (0.42, hot), (0.5, .white), (0.58, hot), (0.72, glow), (1, .black)].map { .init(color: $0.1, location: $0.0) }), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
         }),
         ("great", metal(GearLab.great, runes: 14)), ("great-runes", runes(GearLab.great, 14)),
         ("pinion", metal(GearLab.pinion, runes: 8)), ("pinion-runes", runes(GearLab.pinion, 8)), ("slow", metal(GearLab.slow, runes: 0))]
    }

    static func export() {
        guard ProcessInfo.processInfo.arguments.contains("-gearExport") else { return }
        for (name, image) in all { if let image { try? UIImage(cgImage: image).pngData()?.write(to: URL.documentsDirectory.appending(path: "gear-\(name).png")) } }
    }

    private static func ring(_ w: GearWheel, _ count: Int, _ g: inout GraphicsContext) {
        let band = w.root - w.rim
        Forge.runeRing(count, radius: w.root - band / 2 + 0.6, height: band * 0.74, width: 0.95, first: count, in: &g)
    }

    /// Old brass, marked by the years, with the runes' grooves.
    private static func metal(_ w: GearWheel, runes count: Int) -> CGImage? {
        let reach = w.cog.radius + w.tooth, size = CGSize(width: reach * 2, height: reach * 2)
        return draw(size) { g, _ in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(count == 0 ? Color(red: 0.36, green: 0.22, blue: 0.11) : Color(red: 0.84, green: 0.6, blue: 0.31)))
            g.translateBy(x: reach, y: reach)
            Forge.age(Forge.circle(reach * 1.3), radius: reach, seed: w.cog.teeth, in: &g)
            if count == 0 { Forge.braid((w.root + w.rim) / 2, waves: w.cog.teeth, deep: 1.5, in: &g) } else { ring(w, count, &g) }
        }
    }

    /// The fire in the runes, on black.
    private static func runes(_ w: GearWheel, _ count: Int) -> CGImage? {
        let reach = w.cog.radius + w.tooth, size = CGSize(width: reach * 2, height: reach * 2)
        return draw(size) { g, _ in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            g.translateBy(x: reach, y: reach)
            ring(w, count, &g)
        }
    }

    private static func draw(_ size: CGSize, _ paint: @escaping (inout GraphicsContext, CGSize) -> Void) -> CGImage? {
        let renderer = ImageRenderer(content: Canvas { g, s in paint(&g, s) }.frame(width: size.width, height: size.height))
        renderer.scale = 2.4
        return renderer.cgImage
    }
}
#endif
