import SceneKit
import simd

/// One of the 3D gears: where it stands and the measures its spokes and rim are built from. With no spokes it's an open ring.
nonisolated struct GearWheel {
    let cog: Cog, thick: Double, twist: Double, level: Double, spokes: Int, sweep: Double
    var band: Double?
    var tint = SIMD3<Float>(repeating: 1)

    var tooth: Double { 2 * cog.radius / Double(cog.teeth) }
    /// The bottom of the teeth, the inside of the rim, and the hub.
    var root: Double { cog.radius - 1.05 * tooth }
    var rim: Double { root - (band ?? min(15, max(5, cog.radius * 0.2))) }
    var hub: Double { min(22, cog.radius * 0.3) }
    var face: Double { level + thick / 2 }

    /// Where a spoke's ridge is, from the hub (0) to the rim (1), with the wheel at 0.
    func ridge(_ spoke: Int, _ k: Double) -> SIMD3<Float> { GearMesh.at(hub + (rim - hub) * k, angle(of: spoke, k), level + thick * 0.225 + 1) }
    func angle(of spoke: Int, _ k: Double) -> Double { Double(spoke) / Double(spokes) * 2 * .pi + sweep * k * k }

    /// The wheel of `teeth` that this one drives in the direction `degrees`, its teeth leaning the other way.
    func driving(teeth: Int, degrees: Double, spokes: Int, sweep: Double) -> GearWheel {
        let other = cog.meshed(teeth: teeth, degrees: degrees)
        return GearWheel(cog: other, thick: thick, twist: GearMesh.twist(meshing: cog, twisted: twist, with: other), level: level, spokes: spokes, sweep: sweep, tint: tint)
    }
}

/// One strike of lightning: a trunk that leaves the ball and finds its way over the gears to the heart, arcs that split from it and
/// find their own way, and branches that fork off and die out. Every strike is different. Points ride on the wheels, so a bolt
/// turns with its gear.
nonisolated struct Lightning {
    struct Point {
        var wheel: Int?
        var at: SIMD3<Float>
        var time = 0.0
    }
    struct Arc {
        var points: [Point]
        var power: Float
        var isBranch = false
    }

    let wheels: [GearWheel]
    private(set) var arcs: [Arc] = []

    /// `turned`: each wheel's angle as the strike begins. `ways`: the wheels a bolt may cross, in order. `heart`: its middle.
    init(_ wheels: [GearWheel], turned: [Double], from ball: SIMD3<Float>, ways: [[Int]], heart: SIMD3<Float>, using dice: inout some RandomNumberGenerator) {
        self.wheels = wheels
        var ways = ways.shuffled(using: &dice)
        let trunk = walk(from: Point(wheel: nil, at: ball), over: ways.removeFirst(), turned, heart, using: &dice)
        arcs = [Arc(points: timed(jagged(trunk, turned, using: &dice), turned, from: 0, to: 1), power: 1)]
        for _ in 0..<[0, 1, 1, 1, 2][Int.random(in: 0..<5, using: &dice)] {
            // Splits somewhere along the trunk, or right at the ball.
            let main = arcs[0].points, joint = Bool.random(using: &dice) ? main[0] : main[Int(Double(main.count) * Double.random(in: 0.12...0.55, using: &dice))]
            let path = walk(from: joint, over: ways.removeFirst(), turned, heart, using: &dice)
            arcs.append(Arc(points: timed(jagged(path, turned, using: &dice), turned, from: joint.time, to: Double.random(in: 0.94...1.12, using: &dice)), power: 0.85))
        }
        for arc in arcs {
            for i in arc.points.indices.dropFirst().dropLast(2) where arcs.count < 30 && Double.random(in: 0...1, using: &dice) < 0.11 {
                let along = world(arc.points[i + 1], turned) - world(arc.points[i], turned)
                let lean = Float.random(in: 0.4...1.4, using: &dice) * (Bool.random(using: &dice) ? 1 : -1)
                branch(arc.points[i], heading: atan2(along.y, along.x) + lean, long: .random(in: 9...38, using: &dice), power: 0.8, depth: 0, turned, using: &dice)
            }
        }
    }

    /// Where a point is now that its wheel has turned.
    func world(_ p: Point, _ turned: [Double]) -> SIMD3<Float> {
        guard let w = p.wheel else { return p.at }
        let c = Float(cos(turned[w])), s = Float(sin(turned[w])), m = wheels[w].cog.center
        return SIMD3(p.at.x * c - p.at.y * s + Float(m.x), p.at.x * s + p.at.y * c + Float(m.y), p.at.z)
    }

    /// The same place, riding on a wheel.
    private func riding(_ wheel: Int?, _ q: SIMD3<Float>, _ turned: [Double]) -> Point {
        guard let w = wheel else { return Point(wheel: nil, at: q) }
        let c = Float(cos(turned[w])), s = Float(sin(turned[w])), x = q.x - Float(wheels[w].cog.center.x), y = q.y - Float(wheels[w].cog.center.y)
        return Point(wheel: w, at: SIMD3(x * c + y * s, y * c - x * s, q.z))
    }

    // MARK: Finding a way

    /// Along the teeth, in and out of each gap, slipping over the edge and back between the front and the side of the wheel.
    private func crawl(_ n: Int, from: Double, to: Double, using dice: inout some RandomNumberGenerator) -> [Point] {
        let w = wheels[n], low = min(from, to), high = max(from, to), turn = 2 * Double.pi, slips = Double.random(in: 0...(2 * .pi), using: &dice)
        let found = GearMesh.outline(w.cog, turned: 0).map { p in (r: p.r, a: low + (p.a - low) - turn * floor((p.a - low) / turn)) }.filter { $0.a <= high }.sorted { $0.a < $1.a }
        let way = found.map { p in
            let deep = max(0, sin(p.a * 2.6 + slips)) * w.thick * 0.7, over = deep > 1 ? 0.9 : -0.4
            return Point(wheel: n, at: GearMesh.at(p.r + over, p.a + w.twist * (0.5 - deep / w.thick), w.face + 1.1 - deep))
        }
        return from < to ? way : way.reversed()
    }

    /// From a point to the heart: onto the nearest teeth of each wheel in turn, along them, and perhaps in along a spoke. Between two
    /// wheels it leaps, through whatever opening lies in between.
    private func walk(from start: Point, over way: [Int], _ turned: [Double], _ heart: SIMD3<Float>, using dice: inout some RandomNumberGenerator) -> [Point] {
        var path = [start], here = world(start, turned)
        func isSeen(_ w: GearWheel, _ a: Double) -> Bool { abs(w.cog.center.x + w.cog.radius * cos(a)) < 88 && abs(w.cog.center.y + w.cog.radius * sin(a)) < 106 }
        for n in way {
            let w = wheels[n], enter = atan2(Double(here.y) - w.cog.center.y, Double(here.x) - w.cog.center.x)
            let long = min(1.7, 85 / w.cog.radius) * Double.random(in: 0.35...1, using: &dice), sides = [1.0, -1.0].shuffled(using: &dice)
            // Rather along the part that shows.
            let end = enter + long * (sides.first { isSeen(w, enter + $0 * long) } ?? sides[0])
            path += crawl(n, from: enter - turned[n], to: end - turned[n], using: &dice)
            let inner = end - turned[n]
            path.append(Point(wheel: n, at: GearMesh.at(w.rim + 1, inner, w.face + 1)))
            if w.spokes > 0, Double.random(in: 0...1, using: &dice) < 0.65 {
                let spoke = Int(((inner - w.sweep) / (2 * .pi) * Double(w.spokes)).rounded()), stops = Double.random(in: 0...0.5, using: &dice)
                for k in stride(from: 1.0, through: stops, by: -0.25) { path.append(Point(wheel: n, at: w.ridge(spoke, k))) }
            }
            here = world(path[path.count - 1], turned)
        }
        // Onto the heart and up over it.
        let a = Double(atan2(here.y - heart.y, here.x - heart.x))
        for (r, z) in [(15.0, 1.5), (9.0, 8.0), (3.0, 11.8)] { path.append(Point(wheel: nil, at: heart + GearMesh.at(r, a, z))) }
        return path
    }

    /// Breaks each long step into crooked short ones.
    private func jagged(_ path: [Point], _ turned: [Double], using dice: inout some RandomNumberGenerator) -> [Point] {
        var out = [path[0]]
        func split(_ p: Point, _ q: Point, _ depth: Int) {
            let a = world(p, turned), b = world(q, turned), long = simd_distance(a, b)
            guard long > 3.4, depth < 5 else { out.append(q); return }
            let d = b - a, across = SIMD3(-d.y, d.x, 0) / long, bend = Float.random(in: -0.24...0.24, using: &dice) * long
            let along = Float.random(in: 0.38...0.62, using: &dice)
            var m = a + d * along + across * bend
            m.z += .random(in: -0.03...0.09, using: &dice) * long
            let middle = riding(p.wheel, m, turned)
            split(p, middle, depth + 1); split(middle, q, depth + 1)
        }
        for (p, q) in zip(path, path.dropFirst()) { split(p, q, 0) }
        return out
    }

    /// Stamps each point with when the bolt gets there, at an even speed.
    private func timed(_ path: [Point], _ turned: [Double], from: Double, to: Double) -> [Point] {
        var out = path, run = 0.0
        let steps = zip(path, path.dropFirst()).map { Double(simd_distance(world($0, turned), world($1, turned))) }, all = max(0.001, steps.reduce(0, +))
        out[0].time = from
        for (i, s) in steps.enumerated() { run += s; out[i + 1].time = from + (to - from) * run / all }
        return out
    }

    /// A side branch that wanders off, sinks into the openings, may fork again, and dies out.
    private mutating func branch(_ root: Point, heading: Float, long: Double, power: Float, depth: Int, _ turned: [Double], using dice: inout some RandomNumberGenerator) {
        var points = [root], at = world(root, turned), heading = heading
        let steps = max(2, Int(long / 2.6)), sinks = Float.random(in: -1.3...0.25, using: &dice)
        for i in 1...steps {
            heading += .random(in: -0.75...0.75, using: &dice)
            at += SIMD3(cos(heading) * 2.6, sin(heading) * 2.6, sinks + .random(in: -0.4...0.4, using: &dice))
            var p = riding(root.wheel, at, turned)
            p.time = root.time + Double(i) * 0.012
            points.append(p)
            if depth < 2, i > 1, i < steps, arcs.count < 40, Double.random(in: 0...1, using: &dice) < 0.16 {
                branch(p, heading: heading + (Bool.random(using: &dice) ? 0.8 : -0.8), long: long * .random(in: 0.3...0.6, using: &dice), power: power * 0.7, depth: depth + 1, turned, using: &dice)
            }
        }
        arcs.append(Arc(points: points, power: power, isBranch: true))
    }

    // MARK: Drawing

    /// How bright it is `after` seconds past reaching the heart: two flashes.
    static func glow(after: Double) -> Double { after <= 0 ? 0 : max(exp(-pow((after - 0.05) / 0.045, 2)), 0.85 * exp(-pow((after - 0.24) / 0.07, 2))) }
    /// Seconds from reaching the heart until it's gone.
    static let fades = 0.55

    /// Adds its glowing strips, brightest at the growing tips and along the trunk, and says where the trunk's tip is.
    func draw(into glow: inout Glow, grown: Double, after: Double, turned: [Double]) -> SIMD3<Float>? {
        var head: SIMD3<Float>?
        let flash = Float(Self.glow(after: after)), left = Float(max(0, 1 - after / Self.fades))
        for (n, arc) in arcs.enumerated() {
            let shown = arc.points.prefix { after > 0 || $0.time <= grown }
            guard shown.count > 1 else { continue }
            let line = shown.map { world($0, turned) + SIMD3(.random(in: -0.55...0.55), .random(in: -0.55...0.55), .random(in: -0.1...0.4)) }
            if n == 0 { head = line[line.count - 1] }
            glow.strip(line, .bolt) { i in
                let k = Float(i) / Float(line.count - 1), age = Float(max(0, grown - shown[i].time))
                // While it grows, light runs with the tip; as it lands, all of it lights at once.
                let bright = after > 0 ? arc.power * (arc.isBranch ? 0.4 * left + 0.75 * flash : 0.35 * left + 0.9 * flash) : arc.power * max(0.4, 1 - age * 2.2)
                let wide = arc.isBranch ? 2.3 * arc.power * (1.15 - k) + 0.5 : (2.1 + 1.5 * flash) * arc.power + (after > 0 ? 0 : 0.9 * max(0, 1 - age * 8))
                return (wide, SIMD3(repeating: bright))
            }
        }
        return head
    }
}

/// Everything made of light, gathered into one part each time it's drawn: bolts, flames, sparks and halos.
nonisolated struct Glow {
    enum Look { case bolt, flame }
    let eye: SIMD3<Float>
    private var points: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], triangles: [UInt16] = []

    init(eye: SIMD3<Float>) { self.eye = eye }

    /// A strip along a line that faces the eye. `look` gives half its width and its color at each point.
    mutating func strip(_ line: [SIMD3<Float>], _ kind: Look, _ look: (Int) -> (Float, SIMD3<Float>)) {
        guard line.count > 1, points.count + line.count * 2 < 60_000 else { return }
        let left: Float = kind == .bolt ? 0.01 : 0.26, right: Float = kind == .bolt ? 0.24 : 0.49
        for i in line.indices {
            let along = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)], across = simd_cross(along, eye - line[i]), size = simd_length(across), (wide, color) = look(i), first = UInt16(points.count)
            let side = size > 0.001 ? across / size * wide : SIMD3(wide, 0, 0)
            points += [line[i] + side, line[i] - side]; colors += [color, color]; uvs += [SIMD2(left, 0.5), SIMD2(right, 0.5)]
            if i > 0 { triangles += [first - 2, first - 1, first, first - 1, first + 1, first] }
        }
    }

    /// A soft round light.
    mutating func spot(_ p: SIMD3<Float>, _ radius: Float, _ color: SIMD3<Float>) {
        let first = UInt16(points.count)
        for (x, y) in [(Float(-1), Float(-1)), (1, -1), (1, 1), (-1, 1)] { points.append(p + SIMD3(x * radius, y * radius, 0)); colors.append(color); uvs.append(SIMD2(0.75 + x * 0.24, 0.5 - y * 0.48)) }
        triangles += [0, 1, 2, 0, 2, 3].map { first + $0 }
    }

    /// A lit pane, `inner` in the middle and `outer` around its edge.
    mutating func pane(_ middle: SIMD3<Float>, _ rim: [SIMD3<Float>], _ inner: SIMD3<Float>, _ outer: SIMD3<Float>) {
        let first = UInt16(points.count), n = UInt16(rim.count)
        points += [middle] + rim; colors += [inner] + rim.map { _ in outer }; uvs += Array(repeating: SIMD2(0.375, 0.5), count: rim.count + 1)
        for i in 0..<n { triangles += [first, first + 1 + i, first + 1 + (i + 1) % n] }
    }

    var geometry: SCNGeometry { SCNGeometry(sources: [GearMesh.source(points, .vertex, 3), GearMesh.source(colors, .color, 3), GearMesh.source(uvs, .texcoord, 2)], elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)]) }
}
