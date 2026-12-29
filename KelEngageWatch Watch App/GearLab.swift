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
            Text(note).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Forge.pale).shadow(color: .black, radius: 2).padding(.bottom, -14)
        }
        .background(.black)
        .task {
            lab = GearLab(calm: reduceMotion)
            #if DEBUG
            if ClockDemo.isOn { return }
            #endif
            await HeartRate.shared.start()
        }
        .task(id: rests) {
            lab?.rests = rests
            guard !rests else { return }
            let device = WKInterfaceDevice.current(), from = Date.now
            device.isBatteryMonitoringEnabled = true
            let full = device.batteryLevel
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let lab, !Task.isCancelled else { continue }
                lab.rests = false
                #if DEBUG
                lab.bpm = ClockDemo.bpm ?? HeartRate.shared.bpm(at: .now)
                #else
                lab.bpm = HeartRate.shared.bpm(at: .now)
                #endif
                let pace = lab.pace(), minutes = Int(Date.now.timeIntervalSince(from) / 60)
                note = "\(pace.frames) fps · slowest \(pace.slowest) ms" + (minutes > 0 && full > 0 ? "\n\(minutes) min · battery −\(Int(((full - device.batteryLevel) * 100).rounded()))%" : "")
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
    static let great = Cog(center: CGPoint(x: 0, y: 24), radius: 57, teeth: 28), pinion = great.meshed(teeth: 16, degrees: -62)
    static let thick = 16.0, twist = 0.3, level = -22.0
    /// Without a measured heart rate the test still beats, at a resting pace.
    static let resting = 60.0

    private struct Shared { var size = CGSize(width: 184, height: 224), bpm: Double?, frames = 0, slowest = 0.0, since = 0.0, last = 0.0, rests = false }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    var size: CGSize { get { shared.withLock { $0.size } } set { shared.withLock { $0.size = newValue } } }
    var bpm: Double? { get { shared.withLock { $0.bpm } } set { shared.withLock { $0.bpm = newValue } } }

    let scene = SCNScene(), camera = SCNNode()
    private let calm: Bool, motion = CMMotionManager()
    private let greatNode = SCNNode(), pinionNode = SCNNode(), deepNode = SCNNode(), heartNode = SCNNode(), boltNode = SCNNode()
    private let spark = SCNLight(), sparkNode = SCNNode(), under = SCNLight(), teal = SCNNode(), red = SCNNode()
    private let heartSkin = SCNMaterial(), boltSkin = SCNMaterial()
    private var eyes = EyeGuess(), seen = SIMD2<Double>(0, 0), before: Double?, clock = 0.0, beats = 0.0, frame = 0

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

    @MainActor init(calm: Bool) {
        self.calm = calm
        super.init()
        build()
        rests = false
    }

    // MARK: Each frame

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let (size, bpm) = shared.withLock { s in
            if s.last > 0 { s.slowest = max(s.slowest, time - s.last); s.frames += 1 } else { s.since = time; s.frames = 0 }
            s.last = time
            return (s.size, s.bpm ?? Self.resting)
        }
        let dt = min(0.1, max(0, time - (before ?? time)))
        before = time; clock += dt; beats += dt * bpm / 60; frame += 1
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }

        look(dt)
        camera.simdPosition = SIMD3(Float(seen.x * Self.away), Float(seen.y * Self.away), Float(Self.away))
        camera.camera?.projectionTransform = EyeGuess.window(CGSize(width: 184, height: 184 * size.height / max(1, size.width)), eye: SIMD3(seen.x * Self.away, seen.y * Self.away, Self.away))

        let great = clock * 0.22, pinion = Self.pinion.angle(drivenBy: Self.great, at: great)
        greatNode.eulerAngles.z = Float(great.remainder(dividingBy: 2 * .pi)); pinionNode.eulerAngles.z = Float(pinion.remainder(dividingBy: 2 * .pi)); deepNode.eulerAngles.z = Float(-clock * 0.07)

        let beat = HeartRate.glow(at: beats, bpm: 60)
        heartNode.simdScale = SIMD3(repeating: Float(1 + 0.09 * beat))
        heartSkin.emission.intensity = 0.25 + 0.95 * beat
        under.intensity = 500 + 900 * beat
        under.color = UIColor(red: 0.25 + 0.75 * beat, green: 0.9 - 0.7 * beat, blue: 0.85 - 0.73 * beat, alpha: 1)
        teal.opacity = 0.42 * (1 - 0.8 * beat); red.opacity = 0.08 + 0.72 * beat
        strike(great, pinion)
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
        seen += (to - seen) * min(1, dt * 14)
    }

    /// `-gearTilt 0.4,0.2` holds the simulator's view still, for pictures.
    private static let pose: SIMD2<Double>? = {
        guard let p = UserDefaults.standard.string(forKey: "gearTilt")?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 else { return nil }
        return SIMD2(p[0], p[1])
    }()

    // MARK: Lightning

    /// Every fourth beat a bolt crawls along the pinion's teeth, jumps where the wheels meet, follows the great wheel and runs down
    /// a spoke, reaching the heart as it beats.
    private func strike(_ great: Double, _ pinion: Double) {
        let phase = (beats + 0.88).truncatingRemainder(dividingBy: 4) / 4, start = 0.62, along = (phase - start) / (1 - start)
        guard !calm, along > 0 else { boltNode.isHidden = true; spark.intensity = 0; return }
        guard frame % 2 == 0 || boltNode.isHidden else { return }
        let side = Int((beats + 0.88) / 4) % 2 == 0 ? 1.0 : -1.0
        let path = Self.bolt(great: great, pinion: pinion, side: side), head = min(path.count - 1, Int(along * 1.05 * Double(path.count))), tail = max(0, head - path.count * 2 / 5)
        guard head - tail > 1 else { return }
        var part = Array(path[tail...head])
        for i in part.indices { part[i] += SIMD3(.random(in: -0.9...0.9), .random(in: -0.9...0.9), .random(in: -0.5...0.8)) }
        // A short fork that reaches out from the head.
        var fork = [part[part.count - 1]]
        let away = Float.random(in: 0...(2 * .pi))
        for _ in 0..<4 { fork.append(fork[fork.count - 1] + SIMD3(2.6 * cos(away) + .random(in: -1.6...1.6), 2.6 * sin(away) + .random(in: -1.6...1.6), 0.3)) }
        let ribbon = Self.ribbon([part, fork])
        ribbon.firstMaterial = boltSkin
        boltNode.geometry = ribbon; boltNode.isHidden = false
        sparkNode.simdPosition = path[head] + SIMD3(0, 0, 14)
        spark.intensity = .random(in: 700...1700)
    }

    /// The bolt's whole way, just above the teeth.
    static func bolt(great: Double, pinion: Double, side: Double) -> [SIMD3<Float>] {
        let z = level + thick / 2 + 1.2, meet = atan2(Self.pinion.center.y - Self.great.center.y, Self.pinion.center.x - Self.great.center.x)
        func crawl(_ cog: Cog, _ angle: Double, from: Double, to: Double) -> [SIMD3<Float>] {
            let low = min(from, to), high = max(from, to), turn = 2 * Double.pi
            let found = GearMesh.outline(cog, turned: angle + twist(of: cog) / 2, inset: 0.4).map { p in (r: p.r, a: low + (p.a - low) - turn * floor((p.a - low) / turn)) }.filter { $0.a <= high }.sorted { $0.a < $1.a }
            let way = found.map { SIMD3(Float(cog.center.x + $0.r * cos($0.a)), Float(cog.center.y + $0.r * sin($0.a)), Float(z)) }
            return from < to ? way : way.reversed()
        }
        var path = crawl(Self.pinion, pinion, from: meet + .pi - side * 2.4, to: meet + .pi) + crawl(Self.great, great, from: meet, to: meet + side * 1.9)
        let last = path[path.count - 1], heart = SIMD3(Float(Self.great.center.x), Float(Self.great.center.y), Float(z + 6))
        for i in 1...8 { path.append(last + (heart - last) * Float(i) / 8 * 0.75) }
        return path
    }

    static func twist(of cog: Cog) -> Double { cog.teeth == great.teeth ? twist : GearMesh.twist(meshing: great, twisted: twist, with: pinion) }

    /// Flat glowing strips along each line.
    private static func ribbon(_ lines: [[SIMD3<Float>]]) -> SCNGeometry {
        var points: [SCNVector3] = [], uvs: [CGPoint] = [], triangles: [UInt16] = []
        for (n, line) in lines.enumerated() {
            for i in line.indices {
                let d = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)], l = max(0.01, hypot(d.x, d.y)), k = Float(i) / Float(line.count - 1)
                let w: Float = n == 0 ? 1.4 + 2.4 * k : 2.6 * (1 - k), side = SIMD3(-d.y / l * w, d.x / l * w, 0), first = UInt16(points.count)
                points += [SCNVector3(line[i] + side), SCNVector3(line[i] - side)]
                uvs += [CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)]
                if i > 0 { triangles += [first - 2, first - 1, first, first - 1, first + 1, first] }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(textureCoordinates: uvs)], elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)])
    }

    // MARK: Building it

    @MainActor private func build() {
        let root = scene.rootNode
        scene.background.contents = UIColor.black
        scene.lightingEnvironment.contents = Self.picture(CGSize(width: 128, height: 64)) { g, size in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Color(white: 0.5), Color(red: 0.62, green: 0.42, blue: 0.24), Color(red: 0.1, green: 0.06, blue: 0.04), .black]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for x in [14.0, 50, 84, 112] { g.fill(Path(ellipseIn: CGRect(x: x, y: 12, width: 14, height: 18)), with: .color(Color(red: 1, green: 0.93, blue: 0.8))) }
        }
        scene.lightingEnvironment.intensity = 2.4
        camera.camera = SCNCamera()
        root.addChildNode(camera)

        // The case: a box sunk into the watch, with the clock's own back plate at the bottom.
        let w = 184.0, h = 224.0, deep = 62.0
        let plate = SCNMaterial(); plate.lightingModel = .lambert; plate.diffuse.contents = ClockParts.shared.all["back"]?.image; plate.multiply.contents = UIColor(white: 0.75, alpha: 1)
        add(SCNPlane(width: w, height: h), plate, at: SIMD3(0, 0, Float(-deep)))
        let wall = SCNMaterial(); wall.lightingModel = .lambert; wall.isDoubleSided = true
        wall.diffuse.contents = Self.picture(CGSize(width: 64, height: 32)) { g, size in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Forge.brass, Forge.bronze, Forge.shadow, .black]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for x in stride(from: 4.0, to: 64, by: 8) { g.fill(Forge.circle(1.4, at: CGPoint(x: x, y: 5)), with: .color(Forge.shadow)); g.fill(Forge.circle(0.9, at: CGPoint(x: x - 0.2, y: 4.7)), with: .color(Forge.pale)) }
        }
        for (long, x, y, turn) in [(w, 0.0, h / 2, 0.0), (w, 0, -h / 2, Double.pi), (h, -w / 2, 0, Double.pi / 2), (h, w / 2, 0, -Double.pi / 2)] {
            let holder = SCNNode(), side = SCNNode(geometry: SCNPlane(width: long, height: deep))
            side.geometry?.firstMaterial = wall
            side.eulerAngles.x = .pi / 2
            holder.addChildNode(side)
            holder.simdPosition = SIMD3(Float(x), Float(y), Float(-deep / 2)); holder.eulerAngles.z = Float(turn)
            root.addChildNode(holder)
        }
        for (node, name, z) in [(teal, "light", -deep + 1), (red, "heart", -deep + 2)] {
            guard let part = ClockParts.shared.all[name] else { continue }
            let glow = SCNMaterial(); glow.lightingModel = .constant; glow.diffuse.contents = part.image; glow.blendMode = .add; glow.writesToDepthBuffer = false
            node.geometry = SCNPlane(width: 210, height: 210); node.geometry?.firstMaterial = glow; node.simdPosition = SIMD3(0, 10, Float(z))
            root.addChildNode(node)
        }

        // The wheels.
        let pinionTwist = Self.twist(of: Self.pinion)
        greatNode.geometry = GearMesh.helical(Self.great, thick: Self.thick, twist: Self.twist, spokes: 6, sweep: 0.5).geometry
        greatNode.geometry?.firstMaterial = Self.metal(Self.great, runes: 14)
        pinionNode.geometry = GearMesh.helical(Self.pinion, thick: Self.thick, twist: pinionTwist, spokes: 5, sweep: -0.5).geometry
        pinionNode.geometry?.firstMaterial = Self.metal(Self.pinion, runes: 8)
        let slow = Cog(center: CGPoint(x: -34, y: -46), radius: 62, teeth: 30)
        deepNode.geometry = GearMesh.helical(slow, thick: 9, twist: 0.12, spokes: 7, sweep: 0.3).geometry
        deepNode.geometry?.firstMaterial = Self.metal(slow, runes: 0, dark: true)
        for (node, cog, z) in [(greatNode, Self.great, Self.level), (pinionNode, Self.pinion, Self.level), (deepNode, slow, -46)] {
            node.simdPosition = SIMD3(Float(cog.center.x), Float(cog.center.y), Float(z))
            root.addChildNode(node)
        }
        let jewel = SCNMaterial(); jewel.lightingModel = .physicallyBased; jewel.diffuse.contents = UIColor(Forge.red); jewel.emission.contents = UIColor(red: 0.4, green: 0.05, blue: 0.02, alpha: 1); jewel.roughness.contents = 0.15
        let gem = SCNSphere(radius: 5); gem.segmentCount = 18
        add(gem, jewel, at: SIMD3(Float(Self.pinion.center.x), Float(Self.pinion.center.y), Float(Self.level + Self.thick / 2 + 3)))

        // The heart, in its band, nearest the glass.
        heartSkin.lightingModel = .physicallyBased; heartSkin.diffuse.contents = UIColor(red: 0.55, green: 0.04, blue: 0.03, alpha: 1); heartSkin.roughness.contents = 0.22; heartSkin.metalness.contents = 0.2
        heartSkin.emission.contents = UIColor(red: 0.95, green: 0.16, blue: 0.07, alpha: 1)
        let brass = Self.plain()
        let full = SCNNode(geometry: GearMesh.heart(36, thick: 11).geometry), band = SCNNode(geometry: GearMesh.band(36, wide: 2.6, from: -9, to: 1.5).geometry)
        full.geometry?.firstMaterial = heartSkin; band.geometry?.firstMaterial = brass
        heartNode.addChildNode(full); heartNode.addChildNode(band)
        heartNode.simdPosition = SIMD3(Float(Self.great.center.x), Float(Self.great.center.y), -2)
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
        boltSkin.diffuse.contents = Self.picture(CGSize(width: 32, height: 4)) { g, size in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(stops: [(0, Color.black), (0.3, Color(red: 0.03, green: 0.3, blue: 0.36)), (0.43, Color(red: 0.3, green: 0.95, blue: 1)), (0.5, .white), (0.57, Color(red: 0.3, green: 0.95, blue: 1)), (0.7, Color(red: 0.03, green: 0.3, blue: 0.36)), (1, .black)].map { .init(color: $0.1, location: $0.0) }), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
        boltNode.isHidden = true; boltNode.renderingOrder = 10
        root.addChildNode(boltNode)
    }

    @MainActor private func add(_ shape: SCNGeometry, _ skin: SCNMaterial, at p: SIMD3<Float>) {
        shape.firstMaterial = skin
        let node = SCNNode(geometry: shape)
        node.simdPosition = p
        scene.rootNode.addChildNode(node)
    }

    @MainActor private static func plain() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased; m.metalness.contents = 1.0; m.roughness.contents = 0.3; m.diffuse.contents = UIColor(red: 0.8, green: 0.56, blue: 0.27, alpha: 1)
        return m
    }

    /// Old brass with runes burning in the rim, as on the flat clock.
    @MainActor private static func metal(_ cog: Cog, runes count: Int, dark: Bool = false) -> SCNMaterial {
        let m = plain(), tooth = 2 * cog.radius / Double(cog.teeth), reach = cog.radius + tooth, root = cog.radius - 1.05 * tooth, band = max(5, cog.radius * 0.2), size = CGSize(width: reach * 2, height: reach * 2)
        func ring(_ g: inout GraphicsContext, lit: Bool) { Forge.runeRing(count, radius: root - band / 2 + 0.6, height: band * 0.74, width: 0.95, first: count, in: &g) }
        m.diffuse.contents = picture(size) { g, _ in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark ? Color(red: 0.36, green: 0.22, blue: 0.11) : Color(red: 0.84, green: 0.6, blue: 0.31)))
            g.translateBy(x: reach, y: reach)
            Forge.age(Forge.circle(reach * 1.3), radius: reach, seed: cog.teeth, in: &g)
            if count == 0 { Forge.braid(root - band / 2, waves: cog.teeth, deep: 1.5, in: &g) } else { ring(&g, lit: false) }
        }
        if count > 0 {
            m.emission.contents = picture(size) { g, _ in
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                g.translateBy(x: reach, y: reach)
                ring(&g, lit: true)
            }
        }
        return m
    }

    @MainActor private static func picture(_ size: CGSize, _ draw: @escaping (inout GraphicsContext, CGSize) -> Void) -> CGImage? {
        let renderer = ImageRenderer(content: Canvas { g, s in draw(&g, s) }.frame(width: size.width, height: size.height))
        renderer.scale = 2.4
        return renderer.cgImage
    }
}
