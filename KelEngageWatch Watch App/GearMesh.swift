import SceneKit
import simd

// Real 3D parts for the clock (GearClock.swift), in the same points as the flat clock: a 44mm watch is 184 × 224.
// z is 0 at the glass and falls away behind it.

nonisolated struct GearMesh {
    private(set) var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], shades: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], triangles: [UInt16] = []
    /// Half the width of the picture laid over the front: its middle is the part's middle.
    let reach: Float
    /// Colors the whole part: dark for the works at the back, bright for what can be pressed.
    var tint = SIMD3<Float>(repeating: 1)

    init(reach: Double, tint: SIMD3<Float> = SIMD3(repeating: 1)) { self.reach = Float(reach); self.tint = tint }

    /// Four corners in order around the face. It faces along `facing`, or along the normals given for each corner.
    mutating func quad(_ p: [SIMD3<Float>], facing: SIMD3<Float>? = nil, normals n: [SIMD3<Float>]? = nil, shade: [Float], over uv: [SIMD2<Float>]? = nil) {
        let flat = simd_cross(p[1] - p[0], p[2] - p[0]) + simd_cross(p[2] - p[0], p[3] - p[0])
        guard simd_length(flat) > 1e-6 else { return }
        let face = simd_normalize(flat), out = n?[0] ?? facing ?? face, first = UInt16(points.count), flips = simd_dot(face, out) < 0
        for i in 0..<4 {
            points.append(p[i])
            normals.append(n?[i] ?? (flips ? -face : face))
            shades.append(tint * shade[i])
            uvs.append(uv?[i] ?? SIMD2(0.5 + p[i].x / reach / 2, 0.5 - p[i].y / reach / 2))
        }
        triangles += (flips ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3]).map { first + $0 }
    }

    /// A tube wall between two heights, with a smooth round surface.
    mutating func wall(radius r: Double, from low: Double, to high: Double, inside: Bool, shade: (Float, Float), sides: Int = 40) {
        for i in 0..<sides {
            let a = Double(i) / Double(sides) * 2 * .pi, b = Double(i + 1) / Double(sides) * 2 * .pi, s: Float = inside ? -1 : 1
            let na = s * Self.at(1, a, 0), nb = s * Self.at(1, b, 0)
            quad([Self.at(r, a, low), Self.at(r, b, low), Self.at(r, b, high), Self.at(r, a, high)], normals: [na, nb, nb, na], shade: [shade.0, shade.0, shade.1, shade.1])
        }
    }

    /// A flat ring facing the glass, or sloping to a second height.
    mutating func ring(from inner: Double, at innerZ: Double, to outer: Double, at outerZ: Double, shade: (Float, Float), sides: Int = 40) {
        for i in 0..<sides {
            let a = Double(i) / Double(sides) * 2 * .pi, b = Double(i + 1) / Double(sides) * 2 * .pi
            quad([Self.at(inner, a, innerZ), Self.at(outer, a, outerZ), Self.at(outer, b, outerZ), Self.at(inner, b, innerZ)], facing: SIMD3(0, 0, 1), shade: [shade.0, shade.1, shade.1, shade.0])
        }
    }

    static func at(_ r: Double, _ angle: Double, _ z: Double) -> SIMD3<Float> { SIMD3(Float(r * cos(angle)), Float(r * sin(angle)), Float(z)) }

    var geometry: SCNGeometry {
        SCNGeometry(sources: [Self.source(points, .vertex, 3), Self.source(normals, .normal, 3), Self.source(shades, .color, 3), Self.source(uvs, .texcoord, 2)],
                    elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)])
    }

    static func source<V>(_ list: [V], _ semantic: SCNGeometrySource.Semantic, _ parts: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: list.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: list.count, usesFloatComponents: true,
                          componentsPerVector: parts, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<V>.stride)
    }

    // MARK: Parts

    /// The teeth's outline, going around, at a radius `inset` smaller. One tooth points along `angle`. As Forge.teeth, with rounder flanks.
    static func outline(_ cog: Cog, turned angle: Double, inset: Double = 0) -> [(r: Double, a: Double)] {
        let tooth = 2 * cog.radius / Double(cog.teeth), step = 2 * Double.pi / Double(cog.teeth)
        let shape = [(-1.05, -0.31), (0, -0.235), (0.82, -0.12), (0.82, 0.12), (0, 0.235), (-1.05, 0.31)]
        return (0..<cog.teeth).flatMap { i in shape.map { (cog.radius + $0.0 * tooth - inset, angle + (Double(i) + $0.1) * step) } }
    }

    /// A helical gear: its teeth turn by `twist` from the back to the front. Two that mesh lean opposite ways (`twist(meshing:)`).
    static func helical(_ w: GearWheel) -> GearMesh {
        let cog = w.cog, thick = w.thick, twist = w.twist, spokes = w.spokes, sweep = w.sweep, tooth = w.tooth, root = w.root, half = thick / 2, edge = 0.7, rim = w.rim, hub = w.hub
        var m = GearMesh(reach: cog.radius + tooth, tint: w.tint)
        // From the back up: a beveled edge, two steps of the twist, and a beveled edge that catches the light.
        let steps = [(-half, edge)] + (0...2).map { (-half + edge + (thick - 2 * edge) * Double($0) / 2, 0.0) } + [(half, edge)]
        func shade(_ r: Double, _ z: Double) -> Float { Float((0.3 + 0.7 * (z + half) / thick) * (0.45 + 0.55 * min(1, max(0, (r - root) / (1.87 * tooth))))) }
        let loops = steps.map { z, inset in (z, outline(cog, turned: twist * z / thick, inset: inset)) }
        for (low, high) in zip(loops, loops.dropFirst()) {
            for i in low.1.indices {
                let j = (i + 1) % low.1.count, l = low.1, h = high.1
                quad([at(l[i].r, l[i].a, low.0), at(l[j].r, l[j].a, low.0), at(h[j].r, h[j].a, high.0), at(h[i].r, h[i].a, high.0)],
                     shade: [shade(l[i].r, low.0), shade(l[j].r, low.0), shade(h[j].r, high.0), shade(h[i].r, high.0)])
            }
        }
        // The front of the rim, a step down inside it, and its inner wall.
        let front = loops.last!.1
        for i in front.indices {
            let j = (i + 1) % front.count, p = front[i], q = front[j]
            quad([at(rim + 1.2, p.a, half), at(p.r, p.a, half), at(q.r, q.a, half), at(rim + 1.2, q.a, half)], facing: SIMD3(0, 0, 1), shade: [1, 0.95, 0.95, 1])
        }
        ring(&m)
        func ring(_ m: inout GearMesh) {
            m.ring(from: rim, at: half - 1.2, to: rim + 1.2, at: half, shade: (0.9, 1))
            m.wall(radius: rim, from: -half, to: half - 1.2, inside: true, shade: (0.12, 0.75))
            guard spokes > 0 else { return }
            // The hub stands proud of the wheel.
            m.wall(radius: hub, from: -half, to: half + 1.5, inside: false, shade: (0.12, 0.8))
            m.ring(from: hub - 1.5, at: half + 3, to: hub, at: half + 1.5, shade: (1, 0.9))
            m.ring(from: 0, at: half + 3, to: hub - 1.5, at: half + 3, shade: (0.75, 1))
        }
        // Spokes that sweep around, each with a ridge along it.
        for s in 0..<spokes {
            let base = Double(s) / Double(spokes) * 2 * .pi, parts = 6, top = half * 0.45, side = -half * 0.1
            func cut(_ i: Int) -> (left: (Double, Double), middle: (Double, Double), right: (Double, Double)) {
                let k = Double(i) / Double(parts), r = hub - 0.5 + (rim - hub + 1) * k, a = base + sweep * k * k, w = (cog.radius * 0.075 + 0.8 * pow(2 * k - 1, 2)) / r
                return ((r, a - w), (r, a), (r, a + w))
            }
            for i in 0..<parts {
                let p = cut(i), q = cut(i + 1)
                func edge(_ e: KeyPath<(left: (Double, Double), middle: (Double, Double), right: (Double, Double)), (Double, Double)>, _ x: Float) {
                    let a = p[keyPath: e], b = q[keyPath: e]
                    m.quad([at(p.middle.0, p.middle.1, top), at(q.middle.0, q.middle.1, top), at(b.0, b.1, side), at(a.0, a.1, side)], facing: SIMD3(0, 0, 1), shade: [0.95, 0.95, 0.5, 0.5])
                    let out = at(1, a.1 + Double(x) * .pi / 2, 0)
                    m.quad([at(a.0, a.1, side), at(b.0, b.1, side), at(b.0, b.1, -half), at(a.0, a.1, -half)], facing: out, shade: [0.45, 0.45, 0.1, 0.1])
                }
                edge(\.left, -1); edge(\.right, 1)
            }
        }
        return m

        func quad(_ p: [SIMD3<Float>], facing: SIMD3<Float>? = nil, shade: [Float]) { m.quad(p, facing: facing, shade: shade) }
    }

    /// A hoop that shows on both sides, for the gyro.
    static func hoop(_ radius: Double, wide: Double, thick: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: radius * 1.1, tint: tint)
        let h = thick / 2
        m.wall(radius: radius, from: -h, to: h, inside: false, shade: (0.85, 1), sides: 36)
        m.wall(radius: radius - wide, from: -h, to: h, inside: true, shade: (0.7, 0.9), sides: 36)
        m.ring(from: radius - wide, at: h, to: radius, at: h, shade: (1, 1), sides: 36)
        for i in 0..<36 {
            let a = Double(i) / 36 * 2 * .pi, b = Double(i + 1) / 36 * 2 * .pi
            m.quad([at(radius - wide, a, -h), at(radius, a, -h), at(radius, b, -h), at(radius - wide, b, -h)], facing: SIMD3(0, 0, -1), shade: [1, 1, 1, 1])
        }
        return m
    }

    /// Bevel pinions on both ends of an axle along x, where a hoop turns in the next one out.
    static func pivots(at radius: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: radius * 1.1, tint: tint)
        let teeth = 9, step = Double.pi / Double(teeth)
        for side in [-1.0, 1.0] {
            func p(_ x: Double, _ r: Double, _ a: Double) -> SIMD3<Float> { SIMD3(Float(side * x), Float(r * cos(a)), Float(r * sin(a))) }
            for i in 0..<teeth * 2 {
                let a = Double(i) * step, b = a + step, ra = i % 2 == 0 ? 1.0 : 0.72, rb = i % 2 == 0 ? 0.72 : 1.0, out = p(0, 1, (a + b) / 2)
                m.quad([p(radius - 1, 3.8 * ra, a), p(radius - 1, 3.8 * rb, b), p(radius - 4.5, 2 * rb, b), p(radius - 4.5, 2 * ra, a)], facing: out, shade: [Float(ra), Float(rb), Float(rb), Float(ra)])
                m.quad([p(radius - 1, 3.8 * ra, a), p(radius - 1, 3.8 * rb, b), p(radius - 1, 0, b), p(radius - 1.01, 0, a)], facing: SIMD3(Float(side), 0, 0), shade: [1, 1, 0.8, 0.8])
            }
        }
        return m
    }

    /// A worm along x: a screw whose thread fits a wheel with this `pitch` between its teeth.
    static func worm(long: Double, pitch: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: long / 2, tint: tint)
        let along = Int(long / pitch * 10), around = 12
        func r(_ i: Int, _ j: Int) -> Double { 5.2 + 2.1 * cos(Double(j) / Double(around) * 2 * .pi - 2 * .pi * (Double(i) / Double(along) - 0.5) * long / pitch) }
        func p(_ i: Int, _ j: Int) -> SIMD3<Float> { let a = Double(j) / Double(around) * 2 * .pi; return SIMD3(Float((Double(i) / Double(along) - 0.5) * long), Float(r(i, j) * cos(a)), Float(r(i, j) * sin(a))) }
        for i in 0..<along { for j in 0..<around {
            let q = [p(i, j), p(i + 1, j), p(i + 1, j + 1), p(i, j + 1)]
            m.quad(q, facing: SIMD3(0, q[0].y + q[2].y, q[0].z + q[2].z), shade: [r(i, j), r(i + 1, j), r(i + 1, j + 1), r(i, j + 1)].map { Float(0.35 + 0.65 * ($0 - 3.1) / 4.2) })
        } }
        return m
    }

    /// A round body turned about y, from its outline of radius and height, bottom first. Its picture wraps once around.
    static func turned(_ outline: [(r: Double, y: Double)], sides: Int = 20, tint: SIMD3<Float> = SIMD3(repeating: 1)) -> GearMesh {
        var m = GearMesh(reach: 1, tint: tint)
        let count = outline.count - 1
        func p(_ i: Int, _ j: Int) -> SIMD3<Float> { let a = Double(j) / Double(sides) * 2 * .pi; return SIMD3(Float(outline[i].r * sin(a)), Float(outline[i].y), Float(outline[i].r * cos(a))) }
        func n(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let a = Double(j) / Double(sides) * 2 * .pi, u = outline[max(0, i - 1)], v = outline[min(count, i + 1)], dr = v.r - u.r, dy = v.y - u.y
            return simd_normalize(SIMD3(Float(dy * sin(a)), Float(-dr), Float(dy * cos(a))))
        }
        for i in 0..<count { for j in 0..<sides {
            let at = [(i, j), (i, j + 1), (i + 1, j + 1), (i + 1, j)]
            m.quad(at.map { p($0.0, $0.1) }, normals: at.map { n($0.0, $0.1) }, shade: [1, 1, 1, 1], over: at.map { SIMD2(Float($0.1) / Float(sides), 1 - Float($0.0) / Float(count)) })
        } }
        return m
    }

    /// Claws rising from a collar and closing over what it holds: each follows `way`, radius and height, and narrows to a point.
    static func claws(_ count: Int, _ way: [(r: Double, z: Double)], wide: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: way[0].r, tint: tint)
        for c in 0..<count {
            let a = (Double(c) + 0.5) / Double(count) * 2 * .pi, across = at(1, a + .pi / 2, 0)
            func cut(_ i: Int) -> [SIMD3<Float>] {
                let w = wide * (1 - 0.85 * Double(i) / Double(way.count - 1)), p = at(way[i].r, a, way[i].z), out = at(1, a, 0.6) * Float(w)
                return [p - across * Float(w / 2), p + out, p + across * Float(w / 2)]
            }
            for i in 0..<way.count - 1 {
                let p = cut(i), q = cut(i + 1)
                for (u, v) in [(0, 1), (1, 2)] { m.quad([p[u], p[v], q[v], q[u]], facing: at(1, a, 0.6) + across * (u == 0 ? -1 : 1), shade: [u == 1 ? 1 : 0.6, v == 1 ? 1 : 0.6, v == 1 ? 1 : 0.6, u == 1 ? 1 : 0.6]) }
            }
        }
        return m
    }

    /// A star of eight points.
    static func star(_ size: Double) -> GearMesh {
        var m = GearMesh(reach: size)
        for corner in 0..<8 {
            let x = corner & 1 == 0 ? -1.0 : 1, y = corner & 2 == 0 ? -1.0 : 1, z = corner & 4 == 0 ? -1.0 : 1
            let tip = SIMD3(Float(x), Float(y), Float(z)) * Float(size * 0.62), k = Float(size * 0.36), base = [SIMD3(Float(x) * k, 0, 0), SIMD3(0, Float(y) * k, 0), SIMD3(0, 0, Float(z) * k)]
            for i in 0..<3 { m.quad([tip, base[i], base[(i + 1) % 3], tip], facing: tip, shade: [1, 0.7, 0.7, 1]) }
        }
        return m
    }

    /// The hours: twelve iron shields on a hoop, and three bars that hold the heart.
    static func hours(_ radius: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: radius + 12, tint: tint)
        m.ring(from: radius - 1.1, at: 0, to: radius + 1.1, at: 0, shade: (0.9, 0.9), sides: 48)
        m.wall(radius: radius + 1.1, from: -3, to: 0, inside: false, shade: (0.3, 0.7), sides: 48)
        m.wall(radius: radius - 1.1, from: -3, to: 0, inside: true, shade: (0.3, 0.7), sides: 48)
        for h in 1...12 {
            let c = at(radius, .pi / 2 - Double(h) / 12 * 2 * .pi, 0), r = h % 3 == 0 ? 8.6 : 6.6
            for i in 0..<8 {
                let a = (Double(i) + 0.5) / 8 * 2 * .pi, b = a + .pi / 4
                m.quad([c + at(0, 0, 1.6), c + at(r - 1.3, a, 1.6), c + at(r - 1.3, b, 1.6), c + at(0.01, b, 1.6)], facing: SIMD3(0, 0, 1), shade: [1, 1, 1, 1])
                m.quad([c + at(r - 1.3, a, 1.6), c + at(r, a, 0.4), c + at(r, b, 0.4), c + at(r - 1.3, b, 1.6)], shade: [1.5, 1.2, 1.2, 1.5])
                m.quad([c + at(r, a, 0.4), c + at(r, a, -3), c + at(r, b, -3), c + at(r, b, 0.4)], facing: at(1, (a + b) / 2, 0), shade: [0.8, 0.2, 0.2, 0.8])
            }
        }
        for a in [Double.pi / 2, .pi * 7 / 6, .pi * 11 / 6] {
            let side = at(1.5, a + .pi / 2, 0), from = a < .pi ? 23.0 : 17   // The top one ends above the heart.
            m.quad([at(from, a, -12) - side, at(radius, a, -1) - side, at(radius, a, 0), at(from, a, -10.5)], facing: SIMD3(0, 0, 1), shade: [0.6, 0.6, 1.2, 1.2])
            m.quad([at(from, a, -12) + side, at(radius, a, -1) + side, at(radius, a, 0), at(from, a, -10.5)], facing: SIMD3(0, 0, 1), shade: [0.6, 0.6, 1.2, 1.2])
        }
        return m
    }

    /// A sword pointing up from 0,0: a straight blade with a ridge, a guard like two raised wings, a wrapped grip and a pommel.
    static func sword(_ s: Sword, reach: Double) -> GearMesh {
        var m = GearMesh(reach: reach, tint: SIMD3(repeating: 1.25))
        for side in [-1.0, 1] {
            func v(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Float> { SIMD3(Float(side * x), Float(y), Float(z)) }
            for (part, high) in [(s.blade, 1.8), (s.grip, 2.0), (s.pommel, 2.6)] {
                for (p, q) in zip(part, part.dropFirst()) {
                    // The ridge comes down to the edge at a point.
                    let hp = min(high, p.x + 0.4), hq = min(high, q.x + 0.4)
                    m.quad([v(0, p.y, hp), v(p.x, p.y, 0), v(q.x, q.y, 0), v(0, q.y, hq)], facing: SIMD3(0, 0, 1), shade: [1, 1, 1, 1])
                    m.quad([v(p.x, p.y, 0), v(q.x, q.y, 0), v(q.x, q.y, -1.4), v(p.x, p.y, -1.4)], facing: v(1, 0, 0), shade: [0.5, 0.5, 0.2, 0.2])
                }
            }
            for (p, q) in zip(s.wing, s.wing.dropFirst()) {
                let hp = 3.2 - 1.6 * p.x / s.wing[s.wing.count - 1].x, hq = 3.2 - 1.6 * q.x / s.wing[s.wing.count - 1].x, mp = (p.top + p.bottom) / 2, mq = (q.top + q.bottom) / 2
                m.quad([v(p.x, p.top, 1), v(q.x, q.top, 1), v(q.x, mq, hq), v(p.x, mp, hp)], facing: SIMD3(0, 0, 1), shade: [0.8, 0.8, 1.1, 1.1])
                m.quad([v(p.x, p.bottom, 1), v(q.x, q.bottom, 1), v(q.x, mq, hq), v(p.x, mp, hp)], facing: SIMD3(0, 0, 1), shade: [0.6, 0.6, 1.1, 1.1])
                m.quad([v(p.x, p.top, 1), v(q.x, q.top, 1), v(q.x, q.top, -1.6), v(p.x, p.top, -1.6)], facing: SIMD3(0, 1, 0), shade: [0.5, 0.5, 0.2, 0.2])
                m.quad([v(p.x, p.bottom, 1), v(q.x, q.bottom, 1), v(q.x, q.bottom, -1.6), v(p.x, p.bottom, -1.6)], facing: SIMD3(0, -1, 0), shade: [0.4, 0.4, 0.15, 0.15])
            }
        }
        return m
    }

    /// The balance: a rim weighted with screws, on three arms.
    static func balance(_ radius: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = hoop(radius, wide: 2.6, thick: 3.2, tint: tint)
        for i in 0..<12 {
            let a = (Double(i) + 0.5) / 12 * 2 * .pi, across = at(1, a + .pi / 2, 0) * 1.05, up = SIMD3<Float>(0, 0, 1.05), low = at(radius - 0.2, a, 0), top = at(radius + 1.9, a, 0)
            let ends = [-across - up, across - up, across + up, -across + up]
            for k in 0..<4 { m.quad([low + ends[k], low + ends[(k + 1) % 4], top + ends[(k + 1) % 4], top + ends[k]], facing: ends[k] + ends[(k + 1) % 4], shade: [0.6, 0.6, 1.2, 1.2]) }
            m.quad(ends.map { top + $0 }, facing: at(1, a, 0), shade: [1.2, 1.2, 1.2, 1.2])
        }
        for i in 0..<3 {
            let a = Double(i) / 3 * 2 * .pi + .pi / 2, across = at(1, a + .pi / 2, 0) * 1.25, x = at(2, a, 0), y = at(radius - 2, a, 0), up = SIMD3<Float>(0, 0, 1.2), down = SIMD3<Float>(0, 0, -1)
            for s in [Float(-1), 1] {
                m.quad([x + up, y + up, y + across * s, x + across * s], facing: SIMD3(0, 0, 1), shade: [1.1, 1.1, 0.6, 0.6])
                m.quad([x + across * s, y + across * s, y + across * s + down, x + across * s + down], facing: across * s, shade: [0.5, 0.5, 0.2, 0.2])
            }
        }
        return m
    }

    static func plate(_ size: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: size / 2, tint: tint)
        let s = Float(size / 2)
        m.quad([SIMD3(-s, -s, 0), SIMD3(s, -s, 0), SIMD3(s, s, 0), SIMD3(-s, s, 0)], facing: SIMD3(0, 0, 1), shade: [1, 1, 1, 1])
        return m
    }

    /// The twist the wheel meshing with one of `twist` needs: the other way, by the same distance along the teeth.
    static func twist(meshing cog: Cog, twisted twist: Double, with other: Cog) -> Double { -twist * Double(cog.teeth) / Double(other.teeth) }

    /// A heart's outline around 0,0, about `size` wide.
    static func heart(_ size: Double, _ t: Double) -> SIMD2<Float> {
        SIMD2(Float(16 * pow(sin(t), 3)), Float(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t) + 2.5)) * Float(size / 32)
    }

    /// A full, rounded heart.
    static func heart(_ size: Double, thick: Double) -> GearMesh {
        var m = GearMesh(reach: size * 0.6)
        let around = 40, up = 7
        func point(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let v = Double(j) / Double(up) * .pi / 2, p = heart(size, Double(i) / Double(around) * 2 * .pi) * Float(cos(v))
            return SIMD3(p.x, p.y, Float(sin(v) * thick))
        }
        func normal(_ i: Int, _ j: Int) -> SIMD3<Float> {
            guard j < up else { return SIMD3(0, 0, 1) }
            let along = point(i + 1, j) - point(i - 1, j), rise = point(i, j + 1) - point(i, max(0, j - 1)), n = simd_cross(along, rise)
            guard simd_length(n) > 1e-5 else { return SIMD3(0, 0, 1) }
            return simd_normalize(n.z < 0 ? -n : n)
        }
        for i in 0..<around { for j in 0..<up {
            let at = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            m.quad(at.map { point($0.0, $0.1) }, normals: at.map { normal($0.0, $0.1) }, shade: at.map { 0.55 + 0.45 * Float($0.1) / Float(up) })
        } }
        return m
    }

    /// The metal frame that holds the heart, raised along its middle.
    static func band(_ size: Double, wide: Double, from low: Double, to high: Double, tint: SIMD3<Float>) -> GearMesh {
        var m = GearMesh(reach: size * 0.6, tint: tint)
        let around = 48
        for i in 0..<around {
            func p(_ k: Int, _ s: Double, _ z: Double) -> SIMD3<Float> { let q = heart(s, Double(k) / Double(around) * 2 * .pi); return SIMD3(q.x, q.y, Float(z)) }
            let big = size + wide * 2, mid = size + wide
            m.quad([p(i, size, high - 2), p(i + 1, size, high - 2), p(i + 1, mid, high), p(i, mid, high)], facing: SIMD3(0, 0, 1), shade: [0.6, 0.6, 1.1, 1.1])
            m.quad([p(i, mid, high), p(i + 1, mid, high), p(i + 1, big, high - 1.5), p(i, big, high - 1.5)], facing: SIMD3(0, 0, 1), shade: [1.1, 1.1, 0.8, 0.8])
            let out = p(i, big, 0) + p(i + 1, big, 0)
            m.quad([p(i, big, low), p(i + 1, big, low), p(i + 1, big, high - 1.5), p(i, big, high - 1.5)], facing: out, shade: [0.25, 0.25, 0.8, 0.8])
        }
        return m
    }
}

/// The hands' outline, for the 3D swords and for the pictures laid over them: right half only, y toward the point.
nonisolated struct Sword {
    let length: Double, width: Double, hilt: Double
    static let hour = Sword(length: 43, width: 10.5, hilt: 9), minute = Sword(length: 63, width: 8.6, hilt: 14)

    /// A long straight blade that widens into two small spurs above the guard.
    var blade: [(x: Double, y: Double)] {
        let h = width / 2
        return [(0.05, length), (h * 0.5, length - h * 1.15), (h * 0.84, length - h * 2.5), (h * 0.8, length * 0.55), (h * 0.86, hilt + 9), (h * 1.2, hilt + 7.2), (h * 0.86, hilt + 5), (h * 0.86, hilt)]
    }
    /// From the middle of the guard out to the raised tip of the wing.
    var wing: [(x: Double, top: Double, bottom: Double)] {
        let h = width / 2
        return [(0, hilt + 3.4, hilt - 3.2), (h * 0.55, hilt + 2.8, hilt - 2.6), (h + 0.6, hilt + 1.6, hilt - 2.4), (h + 2.4, hilt + 2.4, hilt - 1.6), (h + 3.9, hilt + 4.2, hilt + 0.2), (h + 5, hilt + 6.8, hilt + 3.2), (h + 5.4, hilt + 8.2, hilt + 7.6)]
    }
    var grip: [(x: Double, y: Double)] { [(1.9, hilt - 1.5), (1.6, (hilt - 13) / 2), (1.9, -13)] }
    var pommel: [(x: Double, y: Double)] { [(1.9, -12.4), (3.5, -14), (3.7, -15.6), (2.4, -17.6), (0.05, -19.8)] }
}

/// Where the viewer's eyes are, guessed from how the Watch turns: it has no camera. The eyes stay put in the room while the wrist
/// moves, and wherever the Watch settles becomes straight on again.
nonisolated struct EyeGuess {
    /// Seconds for the view to come back to straight on.
    var settles = 5.0
    private(set) var eyes: SIMD3<Double>?

    /// `turn` takes a direction in the room to the same direction on the Watch, as CMAttitude.rotationMatrix does.
    /// Returns how far the eyes are to the right and up for each step away from the glass; 0,0 is straight on.
    mutating func look(_ turn: simd_double3x3, after dt: Double) -> SIMD2<Double> {
        let front = turn.transpose * SIMD3(0, 0, 1)
        var e = eyes ?? front
        e = simd_normalize(e + (front - e) * min(1, dt / settles))
        // Past about 40° the eyes come along, as they would if the whole arm turned.
        let most = 0.7, off = acos(min(1, max(-1, simd_dot(e, front))))
        if off > most { e = simd_normalize(front + (e - front * cos(off)) / max(1e-6, sin(off)) * tan(most)) }
        eyes = e
        let seen = turn * e
        return SIMD2(seen.x, seen.y) / max(0.2, seen.z)
    }

    /// `look` answers in the sensor's directions, which stay with the case: right is toward the crown. With the crown set to the left
    /// the screen is upside down to them, so both directions turn around.
    static func onScreen(_ seen: SIMD2<Double>, crownOnLeft: Bool) -> SIMD2<Double> {
        crownOnLeft ? -seen : seen
    }

    /// A camera at `eye` looking through a window of `size` at z 0: what's on the glass stays put and what's behind it shifts.
    static func window(_ size: CGSize, eye: SIMD3<Double>, near: Double = 100, far: Double = 1500) -> SCNMatrix4 {
        let k = near / eye.z, l = (-size.width / 2 - eye.x) * k, r = (size.width / 2 - eye.x) * k, b = (-size.height / 2 - eye.y) * k, t = (size.height / 2 - eye.y) * k
        var m = SCNMatrix4Identity
        m.m11 = Float(2 * near / (r - l)); m.m22 = Float(2 * near / (t - b))
        m.m31 = Float((r + l) / (r - l)); m.m32 = Float((t + b) / (t - b)); m.m33 = Float(-(far + near) / (far - near)); m.m34 = -1
        m.m43 = Float(-2 * far * near / (far - near)); m.m44 = 0
        return m
    }
}
