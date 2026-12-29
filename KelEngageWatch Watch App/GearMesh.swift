import SceneKit
import simd

// Real 3D parts for the gear test (GearLab.swift), in the same points as the flat clock: a 44mm watch is 184 × 224.
// z is 0 at the glass and falls away behind it.

nonisolated struct GearMesh {
    private(set) var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], shades: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], triangles: [UInt16] = []
    /// Half the width of the picture laid over the front: its middle is the part's middle.
    let reach: Float

    init(reach: Double) { self.reach = Float(reach) }

    /// Four corners in order around the face. It faces along `facing`, or along the normals given for each corner.
    mutating func quad(_ p: [SIMD3<Float>], facing: SIMD3<Float>? = nil, normals n: [SIMD3<Float>]? = nil, shade: [Float]) {
        let flat = simd_cross(p[1] - p[0], p[2] - p[0]) + simd_cross(p[2] - p[0], p[3] - p[0])
        guard simd_length(flat) > 1e-6 else { return }
        let face = simd_normalize(flat), out = n?[0] ?? facing ?? face, first = UInt16(points.count), flips = simd_dot(face, out) < 0
        for i in 0..<4 {
            points.append(p[i])
            normals.append(n?[i] ?? (flips ? -face : face))
            shades.append(SIMD3(repeating: shade[i]))
            uvs.append(SIMD2(0.5 + p[i].x / reach / 2, 0.5 - p[i].y / reach / 2))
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
        func source<V>(_ list: [V], _ semantic: SCNGeometrySource.Semantic, _ parts: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: list.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: list.count, usesFloatComponents: true,
                              componentsPerVector: parts, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<V>.stride)
        }
        return SCNGeometry(sources: [source(points, .vertex, 3), source(normals, .normal, 3), source(shades, .color, 3), source(uvs, .texcoord, 2)],
                           elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)])
    }

    // MARK: Parts

    /// The teeth's outline, going around, at a radius `inset` smaller. One tooth points along `angle`. As Forge.teeth, with rounder flanks.
    static func outline(_ cog: Cog, turned angle: Double, inset: Double = 0) -> [(r: Double, a: Double)] {
        let tooth = 2 * cog.radius / Double(cog.teeth), step = 2 * Double.pi / Double(cog.teeth)
        let shape = [(-1.05, -0.31), (0, -0.235), (0.82, -0.12), (0.82, 0.12), (0, 0.235), (-1.05, 0.31)]
        return (0..<cog.teeth).flatMap { i in shape.map { (cog.radius + $0.0 * tooth - inset, angle + (Double(i) + $0.1) * step) } }
    }

    /// A helical gear: its teeth turn by `twist` from the back to the front. Two that mesh lean opposite ways (`twist(meshing:)`).
    static func helical(_ cog: Cog, thick: Double, twist: Double, spokes: Int, sweep: Double) -> GearMesh {
        let tooth = 2 * cog.radius / Double(cog.teeth), root = cog.radius - 1.05 * tooth, half = thick / 2, edge = 0.7
        let rim = root - max(5, cog.radius * 0.2), hub = cog.radius * 0.3
        var m = GearMesh(reach: cog.radius + tooth)
        // From the back up: a beveled edge, four steps of the twist, and a beveled edge that catches the light.
        let steps = [(-half, edge)] + (0...4).map { (-half + edge + (thick - 2 * edge) * Double($0) / 4, 0.0) } + [(half, edge)]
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

    /// The metal band that holds the heart.
    static func band(_ size: Double, wide: Double, from low: Double, to high: Double) -> GearMesh {
        var m = GearMesh(reach: size * 0.6)
        let around = 48
        for i in 0..<around {
            func p(_ k: Int, _ s: Double, _ z: Double) -> SIMD3<Float> { let q = heart(s, Double(k) / Double(around) * 2 * .pi); return SIMD3(q.x, q.y, Float(z)) }
            let big = size + wide * 2
            m.quad([p(i, size, high), p(i + 1, size, high), p(i + 1, big, high), p(i, big, high)], facing: SIMD3(0, 0, 1), shade: [0.8, 0.8, 1, 1])
            let out = p(i, big, 0) + p(i + 1, big, 0)
            m.quad([p(i, big, low), p(i + 1, big, low), p(i + 1, big, high), p(i, big, high)], facing: out, shade: [0.25, 0.25, 0.8, 0.8])
        }
        return m
    }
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
