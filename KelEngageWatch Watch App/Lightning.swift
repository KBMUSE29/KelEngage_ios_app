import SceneKit
import simd

/// One of the 3D gears: where it stands and the measures its spokes and rim are built from.
nonisolated struct GearWheel {
    let cog: Cog, thick: Double, twist: Double, level: Double, spokes: Int, sweep: Double

    var tooth: Double { 2 * cog.radius / Double(cog.teeth) }
    /// The bottom of the teeth, the inside of the rim, and the hub.
    var root: Double { cog.radius - 1.05 * tooth }
    var rim: Double { root - max(5, cog.radius * 0.2) }
    var hub: Double { cog.radius * 0.3 }
    var face: Double { level + thick / 2 }

    /// Where a spoke's ridge is, from the hub (0) to the rim (1), with the wheel at 0.
    func ridge(_ spoke: Int, _ k: Double) -> SIMD3<Float> { GearMesh.at(hub + (rim - hub) * k, angle(of: spoke, k), level + thick * 0.225 + 1) }
    func angle(of spoke: Int, _ k: Double) -> Double { Double(spoke) / Double(spokes) * 2 * .pi + sweep * k * k }
}

/// One strike of lightning: a trunk that finds its way over the gears to the heart, arcs that split from it and find their own way,
/// and branches that fork off and die out. Every strike is different. Points ride on the wheels, so a bolt turns with its gear.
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

    /// The small wheel, the great one, and the slow one behind them.
    static let small = 0, great = 1, slow = 2
    let wheels: [GearWheel]
    private(set) var arcs: [Arc] = []

    /// `turned`: each wheel's angle as the strike begins. `heart`: its middle.
    init(_ wheels: [GearWheel], turned: [Double], heart: SIMD3<Float>, using dice: inout some RandomNumberGenerator) {
        self.wheels = wheels
        let a = wheels[Self.small], b = wheels[Self.great], meet = atan2(b.cog.center.y - a.cog.center.y, b.cog.center.x - a.cog.center.x)
        let side = Bool.random(using: &dice) ? 1.0 : -1.0, from = meet - turned[Self.small], into = meet + .pi - turned[Self.great]
        // Over the small wheel to where the two meet: along its teeth, or out along a spoke from the jewel.
        var way: [Point] = []
        if Bool.random(using: &dice) {
            way += crawl(Self.small, from: from - side * .random(in: 1.2...2.8, using: &dice), to: from, using: &dice)
        } else {
            let spoke = Int.random(in: 0..<a.spokes, using: &dice), out = a.angle(of: spoke, 1), turn = (from - out).remainder(dividingBy: 2 * .pi)
            way += stride(from: 0.0, through: 1, by: 0.25).map { Point(wheel: Self.small, at: a.ridge(spoke, $0)) } + crawl(Self.small, from: from - turn, to: from, using: &dice)
        }
        var ways = Way.allCases.shuffled(using: &dice)
        let trunk = way + cross(into, side, ways.removeFirst(), turned, heart, using: &dice)
        let splits = [0, 1, 1, 1, 2][Int.random(in: 0..<5, using: &dice)]
        arcs = [Arc(points: timed(jagged(trunk, turned, using: &dice), turned, from: 0, to: 1), power: 1)]
        // Where the wheels meet, the trunk may split into arcs that each reach the heart their own way.
        let joint = arcs[0].points.min { simd_distance(world($0, turned), world(way[way.count - 1], turned)) < simd_distance(world($1, turned), world(way[way.count - 1], turned)) }!
        for i in 0..<splits {
            let path = [Point(wheel: joint.wheel, at: joint.at)] + cross(into, i == 0 ? -side : side, ways[i], turned, heart, using: &dice)
            arcs.append(Arc(points: timed(jagged(path, turned, using: &dice), turned, from: joint.time, to: .random(in: 0.94...1.12, using: &dice)), power: 0.85))
        }
        for arc in arcs {
            for i in arc.points.indices.dropFirst().dropLast(2) where arcs.count < 34 && Double.random(in: 0...1, using: &dice) < 0.13 {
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

    private enum Way: CaseIterable { case spoke, leaps, through }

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

    /// Over the great wheel, from its teeth at `start` to the heart.
    private func cross(_ start: Double, _ side: Double, _ way: Way, _ turned: [Double], _ heart: SIMD3<Float>, using dice: inout some RandomNumberGenerator) -> [Point] {
        let n = Self.great, w = wheels[n], end = start + side * .random(in: 0.35...1.9, using: &dice), step = 2 * Double.pi / Double(w.spokes)
        var path = crawl(n, from: start, to: end, using: &dice)
        let spoke = Int(((end - w.sweep) / step).rounded())
        func ride(_ p: SIMD3<Float>) { path.append(Point(wheel: n, at: p)) }
        ride(GearMesh.at(w.rim + 1.5, end, w.face + 1))
        var last = 0.0
        switch way {
        case .spoke:
            for k in stride(from: 1.0, through: 0, by: -0.2) { ride(w.ridge(spoke, k)) }
            last = w.angle(of: spoke, 0)
        case .leaps:
            // Across the openings, from spoke to spoke, closing in on the hub.
            let hops = Int.random(in: 2...4, using: &dice)
            for i in 0...hops { ride(w.ridge(spoke + Int(side) * i, 0.95 - 0.9 * Double(i) / Double(hops))) }
            last = w.angle(of: spoke + Int(side) * hops, 0)
        case .through:
            // Down one opening, over whatever lies behind, and up through another.
            let down = w.angle(of: spoke, 0.8) + side * step / 2, up = down + side * step, r = (w.hub + w.rim) / 2, back = wheels[Self.slow]
            ride(GearMesh.at(w.rim - 1, down, w.level + 2)); ride(GearMesh.at(r + 3, down, w.level - w.thick / 2 - 3))
            for i in 0...3 {
                var q = world(Point(wheel: n, at: GearMesh.at(r + .random(in: -7...7, using: &dice), down + (up - down) * Double(i) / 3, 0)), turned)
                let onWheel = hypot(Double(q.x) - back.cog.center.x, Double(q.y) - back.cog.center.y) < back.cog.radius
                q.z = onWheel ? Float(back.face + 1.2) : Float(back.level - back.thick / 2 - 4)
                path.append(riding(onWheel ? Self.slow : nil, q, turned))
            }
            ride(GearMesh.at(r, up, w.level - w.thick / 2 - 1)); ride(GearMesh.at(w.hub + 1, up, w.level + 3))
            last = up
        }
        // Up over the hub and onto the heart.
        ride(GearMesh.at(w.hub * 0.92, last, w.face + 3.8))
        let a = last + turned[n]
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

    /// How the strike looks at `grown` (0 to 1 while it feels its way) and `after` seconds past reaching the heart.
    static func glow(after: Double) -> Double { after <= 0 ? 0 : max(exp(-pow((after - 0.05) / 0.045, 2)), 0.85 * exp(-pow((after - 0.24) / 0.07, 2))) }
    /// Seconds from reaching the heart until it's gone.
    static let fades = 0.55

    /// Glowing strips that face the eye, brightest at the growing tips and along the trunk.
    func shape(grown: Double, after: Double, turned: [Double], eye: SIMD3<Float>) -> (geometry: SCNGeometry, head: SIMD3<Float>)? {
        var points: [SCNVector3] = [], colors: [SIMD3<Float>] = [], uvs: [CGPoint] = [], triangles: [UInt16] = [], head: SIMD3<Float>?
        let flash = Float(Self.glow(after: after)), left = Float(max(0, 1 - after / Self.fades))
        for (n, arc) in arcs.enumerated() {
            let shown = arc.points.prefix { after > 0 || $0.time <= grown }
            guard shown.count > 1 else { continue }
            let line = shown.map { world($0, turned) + SIMD3(.random(in: -0.55...0.55), .random(in: -0.55...0.55), .random(in: -0.1...0.4)) }
            if n == 0 { head = line[line.count - 1] }
            for i in line.indices {
                let along = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)], across = simd_cross(along, eye - line[i]), size = simd_length(across)
                let k = Float(i) / Float(line.count - 1), age = Float(max(0, grown - shown[i].time)), first = UInt16(points.count)
                // While it grows, light runs with the tip; as it lands, all of it lights at once.
                let bright = after > 0 ? arc.power * (arc.isBranch ? 0.4 * left + 0.75 * flash : 0.35 * left + 0.9 * flash) : arc.power * max(0.4, 1 - age * 2.2)
                let wide = arc.isBranch ? 2.3 * arc.power * (1.15 - k) + 0.5 : (2.1 + 1.5 * flash) * arc.power + (after > 0 ? 0 : 0.9 * max(0, 1 - age * 8))
                let side = size > 0.001 ? across / size * wide : SIMD3(wide, 0, 0)
                points += [SCNVector3(line[i] + side), SCNVector3(line[i] - side)]
                colors += [SIMD3(repeating: bright), SIMD3(repeating: bright)]
                uvs += [CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)]
                if i > 0 { triangles += [first - 2, first - 1, first, first - 1, first + 1, first] }
            }
        }
        guard let head else { return nil }
        let light = SCNGeometrySource(data: colors.withUnsafeBytes { Data($0) }, semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        return (SCNGeometry(sources: [SCNGeometrySource(vertices: points), light, SCNGeometrySource(textureCoordinates: uvs)], elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)]), head)
    }
}
