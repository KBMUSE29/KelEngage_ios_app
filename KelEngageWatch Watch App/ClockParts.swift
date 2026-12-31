import SwiftUI

// The flat drawings the 3D clock (GearClock.swift) takes its pictures from, and Kel Engage Studio's face. The movement: where each wheel sits, how fast it turns, and how each part is drawn. Everything is in the
// points of a 44mm watch (184 × 224) and scaled to other sizes. Parts are drawn once into pictures; each frame only turns them.

/// A wheel. Two wheels mesh when they share a tooth size and their pitch circles touch.
nonisolated struct Cog {
    let center: CGPoint
    let radius: Double
    let teeth: Int

    /// The angle this wheel must have for its teeth to sit in the gaps of `driver`, which stands at `angle`.
    func angle(drivenBy driver: Cog, at angle: Double) -> Double {
        let toward = atan2(center.y - driver.center.y, center.x - driver.center.x)
        return toward + .pi + ((toward - angle) * Double(driver.teeth) - .pi) / Double(teeth)
    }

    /// A wheel of `teeth` that touches this one in the direction `degrees`.
    func meshed(teeth count: Int, degrees: Double) -> Cog {
        let r = radius * Double(count) / Double(teeth), a = degrees * .pi / 180
        return Cog(center: CGPoint(x: center.x + (radius + r) * cos(a), y: center.y + (radius + r) * sin(a)), radius: r, teeth: count)
    }
}

nonisolated enum Movement {
    static let size = CGSize(width: 184, height: 224)
    static let middle = CGPoint(x: 92, y: 112)
    /// How much larger it's drawn to fill a screen.
    static func scale(in size: CGSize) -> Double { min(size.width / Self.size.width, size.height / Self.size.height) }

    /// Turns once a minute: 60 teeth, so one passes each second. It drives the four corner wheels.
    static let ring = Cog(center: middle, radius: 74.2, teeth: 60)
    static let corners: [Cog] = [(31, 31), (153, 31), (31, 193), (153, 193)].map { Cog(center: CGPoint(x: $0.0, y: $0.1), radius: 27.2, teeth: 22) }

    /// The train seen through the open dial.
    static let great = Cog(center: CGPoint(x: middle.x - 19, y: middle.y - 17), radius: 25, teeth: 40)
    static let third = great.meshed(teeth: 24, degrees: -17)
    static let fourth = third.meshed(teeth: 28, degrees: 63)
    static let escape = fourth.meshed(teeth: 12, degrees: 107)
    static let first = great.meshed(teeth: 16, degrees: 112)
    /// A slow dark wheel far behind the others.
    static let deep = Cog(center: middle, radius: 48, teeth: 36)
    static let balance = CGPoint(x: middle.x - 3, y: middle.y + 30)

    struct Angles {
        var ring, great, third, fourth, escape, first, deep, balance: Double
        var corners: [Double]
    }

    /// Every wheel's angle at a time in seconds. Each follows from the one that drives it, so teeth never cross.
    static func angles(at t: Double) -> Angles {
        let ring = t.truncatingRemainder(dividingBy: 60) / 60 * 2 * .pi - .pi / 2
        let great = t.truncatingRemainder(dividingBy: 40) / 40 * 2 * .pi
        let third = Self.third.angle(drivenBy: Self.great, at: great)
        let fourth = Self.fourth.angle(drivenBy: Self.third, at: third)
        return Angles(ring: ring, great: great, third: third, fourth: fourth, escape: escape.angle(drivenBy: Self.fourth, at: fourth),
                      first: first.angle(drivenBy: Self.great, at: great), deep: -t.truncatingRemainder(dividingBy: 90) / 90 * 2 * .pi,
                      balance: sin(t * .pi) * 1.9, corners: corners.map { $0.angle(drivenBy: Self.ring, at: ring) })
    }

    /// Hand angles in radians, clockwise from 12.
    static func hands(_ date: Date, calendar: Calendar = .current) -> (hour: Double, minute: Double, second: Double) {
        let c = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let s = Double(c.second ?? 0) + Double(c.nanosecond ?? 0) / 1e9, m = Double(c.minute ?? 0) + s / 60, h = Double((c.hour ?? 0) % 12) + m / 60
        return (h / 12 * 2 * .pi, m / 60 * 2 * .pi, s / 60 * 2 * .pi)
    }
}

enum Forge {
    static let pale = Color(red: 0.96, green: 0.82, blue: 0.55), brass = Color(red: 0.72, green: 0.5, blue: 0.23)
    static let bronze = Color(red: 0.34, green: 0.2, blue: 0.09), shadow = Color(red: 0.13, green: 0.075, blue: 0.04)
    static let ember = Color(red: 1, green: 0.42, blue: 0.08), hot = Color(red: 1, green: 0.84, blue: 0.5)
    static let energy = Color(red: 0.25, green: 0.93, blue: 0.86), red = Color(red: 1, green: 0.22, blue: 0.14)

    /// Old runes as straight cuts in a 1 × 1 box, the way they were carved. The first twelve mark the hours, from 1 to 12.
    static let runes: [[[(Double, Double)]]] = [
        [[(0.25, 1), (0.25, 0)], [(0.25, 0.42), (0.85, 0.08)], [(0.25, 0.7), (0.85, 0.36)]],
        [[(0.2, 1), (0.2, 0), (0.8, 0.3), (0.8, 1)]],
        [[(0.3, 1), (0.3, 0)], [(0.3, 0.25), (0.8, 0.5), (0.3, 0.75)]],
        [[(0.25, 1), (0.25, 0), (0.85, 0.3)], [(0.25, 0.3), (0.85, 0.6)]],
        [[(0.2, 1), (0.2, 0), (0.75, 0.22), (0.2, 0.48), (0.8, 1)]],
        [[(0.75, 0), (0.25, 0.5), (0.75, 1)]],
        [[(0.1, 0), (0.9, 1)], [(0.9, 0), (0.1, 1)]],
        [[(0.2, 1), (0.2, 0)], [(0.8, 1), (0.8, 0)], [(0.2, 0.35), (0.8, 0.65)]],
        [[(0.5, 1), (0.5, 0)], [(0.15, 0.35), (0.85, 0.65)]],
        [[(0.5, 1), (0.5, 0)], [(0.1, 0.32), (0.5, 0), (0.9, 0.32)]],
        [[(0.15, 1), (0.15, 0), (0.85, 0.5), (0.85, 0)], [(0.85, 0.5), (0.85, 1)], [(0.15, 0.5), (0.85, 0)]],
        [[(0.1, 1), (0.8, 0.35), (0.5, 0), (0.2, 0.35), (0.9, 1)]],
        [[(0.7, 0), (0.25, 0.38), (0.75, 0.62), (0.3, 1)]],
        [[(0.5, 1), (0.5, 0)], [(0.1, 0), (0.5, 0.4), (0.9, 0)]],
        [[(0.5, 0), (0.9, 0.5), (0.5, 1), (0.1, 0.5), (0.5, 0)]],
        [[(0.15, 1), (0.15, 0), (0.85, 1), (0.85, 0), (0.15, 1)]],
        [[(0.15, 1), (0.15, 0), (0.5, 0.35), (0.85, 0), (0.85, 1)]],
    ]
    /// The runes for E N G A G E.
    static let engage = [16, 8, 6, 3, 6, 16]

    static func rune(_ index: Int, in box: CGRect) -> Path {
        Path { p in
            for line in runes[index % runes.count] {
                p.addLines(line.map { CGPoint(x: box.minX + $0.0 * box.width, y: box.minY + $0.1 * box.height) })
            }
        }
    }

    static func circle(_ r: Double, at c: CGPoint = .zero) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }

    /// The outline of a toothed wheel around 0,0, with one tooth pointing right.
    static func teeth(_ cog: Cog) -> Path {
        let tooth = 2 * cog.radius / Double(cog.teeth), tip = cog.radius + 0.82 * tooth, root = cog.radius - 1.05 * tooth, step = 2 * .pi / Double(cog.teeth)
        return Path { p in
            for i in 0..<cog.teeth {
                let a = Double(i) * step
                for (r, off) in [(root, -0.31), (tip, -0.13), (tip, 0.13), (root, 0.31)] {
                    let q = CGPoint(x: r * cos(a + off * step), y: r * sin(a + off * step))
                    if p.isEmpty { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            p.closeSubpath()
        }
    }

    /// Windows between the spokes, from radius `inner` to `outer`.
    static func windows(_ count: Int, inner: Double, outer: Double, spoke: Double) -> Path {
        Path { p in
            for i in 0..<count {
                let from = Double(i) / Double(count) * 2 * .pi, to = Double(i + 1) / Double(count) * 2 * .pi
                let a = spoke / 2 / outer, b = min(spoke / 2 / inner, .pi / Double(count) * 0.8)
                p.addArc(center: .zero, radius: outer, startAngle: .radians(from + a), endAngle: .radians(to - a), clockwise: false)
                p.addArc(center: .zero, radius: inner, startAngle: .radians(to - b), endAngle: .radians(from + b), clockwise: true)
                p.closeSubpath()
            }
        }
    }

    /// Brushed metal: light catches it in four places around the wheel.
    static func metal(_ light: Color = brass, _ dark: Color = bronze, glint: Color = Color(red: 0.86, green: 0.66, blue: 0.36)) -> GraphicsContext.Shading {
        .conicGradient(Gradient(colors: [light, glint, light, dark, light, glint, light, dark, light]), center: .zero, angle: .degrees(-70))
    }

    /// A cut in the metal: a dark groove with fire inside. `lit` false draws the groove alone, for the wheels at rest.
    static func carve(_ path: Path, width: Double, in g: inout GraphicsContext, lit: Bool = true, color: Color = ember, core: Color = hot) {
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        g.stroke(path, with: .color(shadow), style: StrokeStyle(lineWidth: width * 2, lineCap: .round, lineJoin: .round))
        guard lit else { return }
        g.drawLayer { glow in
            glow.addFilter(.blur(radius: width * 1.3))
            glow.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * 2.2, lineCap: .round))
        }
        g.stroke(path, with: .color(color), style: style)
        g.stroke(path, with: .color(core), style: StrokeStyle(lineWidth: width * 0.45, lineCap: .round, lineJoin: .round))
    }

    /// The same marks each time, so a part looks the same on every launch.
    struct Dice {
        var state: UInt64
        init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func roll(_ low: Double, _ high: Double) -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return low + (high - low) * Double(state % 100_000) / 100_000
        }
    }

    /// Centuries under the mountain: soot in the corners, oil and tarnish in patches, verdigris, and scratches.
    static func age(_ shape: Path, radius: Double, seed: Int, in g: inout GraphicsContext) {
        var dice = Dice(seed), c = g
        c.clip(to: shape, style: FillStyle(eoFill: true))
        func spot(_ far: Double) -> CGPoint { let a = dice.roll(0, 2 * .pi), r = radius * dice.roll(0.1, far).squareRoot(); return CGPoint(x: r * cos(a), y: r * sin(a)) }
        c.drawLayer { soot in
            soot.addFilter(.blur(radius: 0.6))
            soot.stroke(shape, with: .color(.black.opacity(0.6)), lineWidth: 0.9)
        }
        c.stroke(shape, with: .color(pale.opacity(0.35)), lineWidth: 0.5)   // Edges worn bright.
        let count = Int(14 + radius * 0.9)
        for _ in 0..<count {
            let p = spot(1.05), w = dice.roll(1.2, 2.5 + radius * 0.11), h = w * dice.roll(0.5, 1.1), dark = dice.roll(0.18, 0.5)
            c.drawLayer { stain in
                stain.addFilter(.blur(radius: w * 0.32))
                stain.fill(Path(ellipseIn: CGRect(x: p.x - w, y: p.y - h, width: 2 * w, height: 2 * h)), with: .color(Color(red: 0.07, green: 0.035, blue: 0.015).opacity(dark)))
            }
        }
        for _ in 0..<count / 2 {
            let p = spot(1.05), r = dice.roll(0.4, 1.4)
            c.drawLayer { green in
                green.addFilter(.blur(radius: 0.5))
                green.fill(circle(r, at: p), with: .color(Color(red: 0.2, green: 0.5, blue: 0.4).opacity(dice.roll(0.25, 0.6))))
            }
        }
        for _ in 0..<count {
            let p = spot(1), a = dice.roll(0, .pi), l = dice.roll(1, 4)
            let cut = Path { $0.move(to: p); $0.addLine(to: CGPoint(x: p.x + l * cos(a), y: p.y + l * sin(a))) }
            c.stroke(cut, with: .color((dice.roll(0, 1) > 0.4 ? shadow : pale).opacity(0.5)), lineWidth: 0.3)
        }
        for _ in 0..<count * 2 { c.fill(circle(dice.roll(0.15, 0.4), at: spot(1.05)), with: .color(.black.opacity(0.6))) }
    }

    /// Two cords woven around a wheel, cut into the metal.
    static func braid(_ radius: Double, waves: Int, deep: Double, width: Double = 0.55, in g: inout GraphicsContext) {
        func cord(_ side: Double) -> Path {
            Path { p in
                for i in 0...waves * 10 {
                    let a = Double(i) / Double(waves * 10) * 2 * .pi, r = radius + side * deep * sin(a * Double(waves)), q = CGPoint(x: r * cos(a), y: r * sin(a))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
        }
        for side in [1.0, -1.0] {
            g.stroke(cord(side), with: .color(shadow), lineWidth: width * 2.2)
            g.stroke(cord(side), with: .color(pale.opacity(0.75)), lineWidth: width * 0.7)
        }
    }

    /// Diamonds cut along each spoke, and rivets where it joins the rim.
    static func dressSpokes(_ count: Int, from inner: Double, to outer: Double, size: Double, in g: inout GraphicsContext) {
        for i in 0..<count {
            var h = g
            h.rotate(by: .radians(Double(i) / Double(count) * 2 * .pi))
            var x = inner + size
            while x < outer - size {
                let d = Path { $0.addLines([CGPoint(x: x - size, y: 0), CGPoint(x: x, y: -size * 0.55), CGPoint(x: x + size, y: 0), CGPoint(x: x, y: size * 0.55)]); $0.closeSubpath() }
                h.fill(d, with: .color(shadow))
                h.stroke(d, with: .color(pale.opacity(0.55)), lineWidth: 0.25)
                x += size * 2.3
            }
            h.fill(circle(size * 0.6, at: CGPoint(x: outer + size * 0.5, y: 0)), with: .color(shadow))
            h.fill(circle(size * 0.4, at: CGPoint(x: outer + size * 0.35, y: -size * 0.15)), with: .color(brass))
        }
    }

    static func runeRing(_ count: Int, radius: Double, height: Double, width: Double, first: Int, in g: inout GraphicsContext) {
        for i in 0..<count {
            var h = g
            h.rotate(by: .radians(Double(i) / Double(count) * 2 * .pi))
            carve(rune(first + i * 5, in: CGRect(x: -height * 0.32, y: -radius - height / 2, width: height * 0.64, height: height)), width: width, in: &h)
        }
    }

    /// A whole wheel: teeth, spokes, a carved rim and a jewel at the hub.
    static func wheel(_ cog: Cog, spokes: Int, runes count: Int, first: Int, dark: Bool = false, in g: inout GraphicsContext) {
        let tooth = 2 * cog.radius / Double(cog.teeth), rim = cog.radius - 1.05 * tooth, band = max(2.2, cog.radius * 0.24), hub = cog.radius * 0.26
        var shape = teeth(cog)
        if rim - band > hub + 2 { shape.addPath(windows(spokes, inner: hub, outer: rim - band, spoke: max(1.6, cog.radius * 0.13))) }
        g.fill(shape, with: dark ? metal(bronze, shadow, glint: brass) : metal(), style: FillStyle(eoFill: true))
        g.stroke(shape, with: .color(shadow.opacity(0.9)), lineWidth: 0.6)
        let inside = rim - band > hub + 2
        if inside { dressSpokes(spokes, from: hub, to: rim - band, size: max(0.7, cog.radius * 0.05), in: &g) }
        if count == 0, inside { braid(rim - band / 2, waves: cog.teeth / 2, deep: band * 0.22, width: 0.4, in: &g) }
        age(shape, radius: cog.radius, seed: cog.teeth * 7 + first, in: &g)
        g.stroke(circle(rim - 0.3), with: .color(pale.opacity(0.4)), lineWidth: 0.4)
        if inside { g.stroke(circle(rim - band + 0.4), with: .color(pale.opacity(0.45)), lineWidth: 0.35) }
        if count > 0 { runeRing(count, radius: rim - band / 2, height: band * 0.72, width: 0.75, first: first, in: &g) }
        g.fill(circle(hub), with: metal(brass, shadow))
        g.stroke(circle(hub), with: .color(shadow), lineWidth: 0.5)
        jewel(hub * 0.5, in: &g)
    }

    static func jewel(_ r: Double, at c: CGPoint = .zero, color: Color = red, in g: inout GraphicsContext) {
        g.fill(circle(r, at: c), with: .radialGradient(Gradient(colors: [hot, color, shadow]), center: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.3), startRadius: 0, endRadius: r * 1.5))
        g.stroke(circle(r, at: c), with: .color(pale.opacity(0.7)), lineWidth: 0.4)
    }

    /// The balance: a heavy rim with weights, and the spring that swings it.
    static func balanceWheel(in g: inout GraphicsContext) {
        var shape = circle(19)
        shape.addPath(windows(3, inner: 4, outer: 16, spoke: 2.2))
        g.fill(shape, with: metal(), style: FillStyle(eoFill: true))
        g.stroke(shape, with: .color(shadow), lineWidth: 0.5)
        age(shape, radius: 19, seed: 31, in: &g)
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * .pi
            g.fill(circle(1.1, at: CGPoint(x: 17.5 * cos(a), y: 17.5 * sin(a))), with: .color(i % 2 == 0 ? pale : shadow))
        }
        let spring = Path { p in
            for i in 0...140 {
                let a = Double(i) / 140 * 5 * 2 * .pi, r = 3.5 + Double(i) / 140 * 10
                let q = CGPoint(x: r * cos(a), y: r * sin(a))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
        g.stroke(spring, with: .color(energy.opacity(0.85)), lineWidth: 0.6)
        g.fill(circle(4), with: metal(brass, shadow))
        jewel(2, in: &g)
    }

    /// A sword pointing up from 0,0: a bright straight blade with runes burning down the middle, a violet winged guard with an amber
    /// stone, a wrapped grip and a pommel.
    static func sword(_ s: Sword, runes count: Int, first: Int, in g: inout GraphicsContext) {
        func shape(_ half: [(x: Double, y: Double)]) -> Path { Path { p in p.addLines((half + half.reversed().map { (-$0.x, $0.y) }).map { CGPoint(x: $0.0, y: -$0.1) }); p.closeSubpath() } }
        let w = s.width, tip = -s.length, hilt = s.hilt
        let violet = Color(red: 0.36, green: 0.3, blue: 0.86), night = Color(red: 0.13, green: 0.09, blue: 0.42), sky = Color(red: 0.66, green: 0.66, blue: 1)
        let blade = shape(s.blade), half = Path { p in p.addLines(([(0, s.length)] + s.blade + [(0, hilt)]).map { CGPoint(x: $0.0, y: -$0.1) }); p.closeSubpath() }
        g.drawLayer { l in l.addFilter(.shadow(color: .black.opacity(0.9), radius: 1.8, x: 0, y: 0)); l.fill(blade, with: .color(shadow)) }
        g.fill(blade, with: .linearGradient(Gradient(colors: [.white, Color(red: 0.8, green: 0.86, blue: 0.93)]), startPoint: CGPoint(x: 0, y: tip), endPoint: .zero))
        g.fill(half, with: .linearGradient(Gradient(colors: [Color(red: 0.74, green: 0.8, blue: 0.88), Color(red: 0.46, green: 0.52, blue: 0.64)]), startPoint: CGPoint(x: 0, y: tip), endPoint: .zero))
        g.stroke(blade, with: .color(.black), lineWidth: 0.7)
        // The groove, and its runes.
        let from = -s.length * 0.82, to = -hilt - 5, cell = (to - from) / Double(count)
        g.stroke(Path { $0.move(to: CGPoint(x: 0, y: from - 1)); $0.addLine(to: CGPoint(x: 0, y: to + 1)) }, with: .color(shadow), style: StrokeStyle(lineWidth: w * 0.38, lineCap: .round))
        for i in 0..<count { carve(rune(first + i * 3, in: CGRect(x: -w * 0.16, y: from + (Double(i) + 0.14) * cell, width: w * 0.32, height: cell * 0.72)), width: 0.7, in: &g) }
        let grip = shape(s.grip)
        g.fill(grip, with: .color(night))
        for y in stride(from: -hilt + 3, to: 13, by: 2) { g.stroke(Path { $0.move(to: CGPoint(x: -1.9, y: y + 0.9)); $0.addLine(to: CGPoint(x: 1.9, y: y)) }, with: .color(sky), lineWidth: 0.6) }
        let guardShape = shape(s.wing.map { ($0.x, $0.top) } + s.wing.reversed().map { ($0.x, $0.bottom) }), pommel = shape(s.pommel)
        for part in [guardShape, pommel] {
            let box = part.boundingRect
            g.fill(part, with: .linearGradient(Gradient(colors: [sky, violet, night]), startPoint: CGPoint(x: 0, y: box.minY), endPoint: CGPoint(x: 0, y: box.maxY)))
            g.stroke(part, with: .color(Color(red: 0.05, green: 0.03, blue: 0.2)), lineWidth: 0.6)
        }
        // Feathers along the wings.
        for side in [-1.0, 1] { for (p, q) in zip(s.wing.dropFirst(2), s.wing.dropFirst(3)) {
            g.stroke(Path { $0.move(to: CGPoint(x: side * p.x, y: -(p.top + p.bottom) / 2)); $0.addLine(to: CGPoint(x: side * q.x, y: -(q.top + q.bottom) / 2)) }, with: .color(sky.opacity(0.9)), lineWidth: 0.6)
        } }
        jewel(1.9, at: CGPoint(x: 0, y: -hilt), color: Color(red: 1, green: 0.72, blue: 0.12), in: &g)
        jewel(1.2, at: CGPoint(x: 0, y: 15.4), color: energy, in: &g)
    }

    /// The still parts under the wheels: dark iron, the light behind the movement, and the plates.
    static func backplate(in g: inout GraphicsContext) {
        g.fill(Path(CGRect(origin: .zero, size: Movement.size)), with: .radialGradient(Gradient(colors: [Color(red: 0.1, green: 0.08, blue: 0.07), .black]), center: Movement.middle, startRadius: 60, endRadius: 140))
        // Riveted iron between the corner wheels.
        for y in [20.0, 204.0] {
            let plate = Path(roundedRect: CGRect(x: 61, y: y - 13, width: 62, height: 26), cornerRadius: 4)
            g.fill(plate, with: .linearGradient(Gradient(colors: [bronze, shadow]), startPoint: CGPoint(x: 0, y: y - 13), endPoint: CGPoint(x: 0, y: y + 13)))
            g.stroke(plate, with: .color(brass.opacity(0.8)), lineWidth: 0.8)
            age(plate, radius: 0, seed: Int(y), in: &g)
            for x in [65.0, 119.0] { for d in [-9.0, 9.0] { g.fill(circle(1.1, at: CGPoint(x: x, y: y + d)), with: .color(brass)) } }
        }
        g.fill(circle(56, at: Movement.middle), with: .color(Color(red: 0.02, green: 0.05, blue: 0.05)))
    }

    /// The name on the lower plate, when there's no heart rate to show there.
    static func name(in g: inout GraphicsContext) {
        for (i, r) in engage.enumerated() { carve(rune(r, in: CGRect(x: -22.2 + Double(i) * 7.8, y: -5, width: 5.4, height: 10)), width: 1, in: &g) }
    }

    /// The fire that beats behind everything.
    static func heart(in g: inout GraphicsContext) {
        g.fill(circle(100), with: .radialGradient(Gradient(stops: [.init(color: Color(red: 1, green: 0.5, blue: 0.35), location: 0), .init(color: Color(red: 1, green: 0.08, blue: 0.04), location: 0.22),
            .init(color: Color(red: 0.75, green: 0, blue: 0.02), location: 0.56), .init(color: Color(red: 0.55, green: 0, blue: 0.02).opacity(0.85), location: 0.78), .init(color: .clear, location: 1)]), center: .zero, startRadius: 0, endRadius: 100))
    }

    static func light(in g: inout GraphicsContext) {
        g.fill(circle(56), with: .radialGradient(Gradient(colors: [Color(red: 0.8, green: 1, blue: 0.96), energy, Color(red: 0.05, green: 0.6, blue: 0.62), Color(red: 0, green: 0.27, blue: 0.32)]), center: .zero, startRadius: 0, endRadius: 56))
    }

    /// The fixed ring with a rune for each hour. The runes themselves burn on top (`hourRune`).
    static func chapter(in g: inout GraphicsContext) {
        var band = circle(66.5); band.addPath(circle(52.5))
        g.fill(band, with: metal(Color(red: 0.3, green: 0.19, blue: 0.1), shadow, glint: bronze), style: FillStyle(eoFill: true))
        age(band, radius: 66.5, seed: 5, in: &g)
        g.stroke(circle(66.5), with: .color(brass), lineWidth: 0.9)
        g.stroke(circle(52.5), with: .color(brass), lineWidth: 1.4)
        for i in 0..<60 where i % 5 != 0 {
            let a = Double(i) / 60 * 2 * .pi
            g.fill(circle(0.7, at: CGPoint(x: 63.6 * sin(a), y: -63.6 * cos(a))), with: .color(pale.opacity(0.75)))
        }
    }

    static func ringWheel(in g: inout GraphicsContext) {
        var shape = teeth(Movement.ring); shape.addPath(circle(66.2))
        g.fill(shape, with: metal(), style: FillStyle(eoFill: true))
        g.stroke(shape, with: .color(shadow), lineWidth: 0.6)
        braid(69, waves: 45, deep: 1.1, in: &g)
        age(shape, radius: 76, seed: 11, in: &g)
        g.stroke(circle(71.2), with: .color(pale.opacity(0.4)), lineWidth: 0.35)
    }

    static func cornerWheel(in g: inout GraphicsContext) {
        let cog = Movement.corners[0]
        var shape = teeth(cog); shape.addPath(circle(19.5))
        g.fill(shape, with: metal(), style: FillStyle(eoFill: true))
        g.stroke(shape, with: .color(shadow), lineWidth: 0.6)
        // A cut between every two runes, and a notch in every tooth.
        for i in 0..<22 {
            var h = g
            h.rotate(by: .radians(Double(i) / 22 * 2 * .pi))
            h.stroke(Path { $0.move(to: CGPoint(x: 25.4, y: 0)); $0.addLine(to: CGPoint(x: 28.2, y: 0)) }, with: .color(shadow), lineWidth: 0.6)
            guard i % 2 == 0 else { continue }
            h.rotate(by: .degrees(8.2))
            for side in [-1.0, 1.0] { h.stroke(Path { $0.move(to: CGPoint(x: 20.6, y: 0)); $0.addLine(to: CGPoint(x: 22.2, y: side * 0.9)); $0.addLine(to: CGPoint(x: 23.8, y: 0)) }, with: .color(shadow), lineWidth: 0.5) }
        }
        age(shape, radius: 29, seed: 23, in: &g)
        g.stroke(circle(24.5), with: .color(pale.opacity(0.4)), lineWidth: 0.35)
        runeRing(11, radius: 22.1, height: 3.6, width: 0.6, first: 3, in: &g)
    }
}

#if DEBUG
/// The parts as pictures, drawn once.
@MainActor
struct ClockParts {
    struct Part {
        let name: String
        let image: CGImage
        /// Width and height in points; the picture is centered on 0,0.
        let size: Double
    }

    private(set) var all: [String: Part] = [:]
    static let shared = ClockParts()

    private init() {
        add("light", 116, Forge.light)
        add("heart", 200, Forge.heart)
        add("name", 60, Forge.name)
        add("deep", 104) { g in
            var shape = Forge.teeth(Movement.deep); shape.addPath(Forge.windows(7, inner: 13, outer: 37, spoke: 5))
            g.fill(shape, with: Forge.metal(Color(red: 0.16, green: 0.1, blue: 0.055), .black, glint: Color(red: 0.3, green: 0.19, blue: 0.09)), style: FillStyle(eoFill: true))
            Forge.dressSpokes(7, from: 13, to: 37, size: 1.8, in: &g)
            Forge.braid(41, waves: 28, deep: 1.6, width: 0.4, in: &g)
            Forge.age(shape, radius: 50, seed: 3, in: &g)
            g.stroke(shape, with: .color(Forge.energy.opacity(0.35)), lineWidth: 0.6)
        }
        add("first", 26) { Forge.wheel(Movement.first, spokes: 4, runes: 0, first: 0, dark: true, in: &$0) }
        add("great", 58) { Forge.wheel(Movement.great, spokes: 5, runes: 12, first: 0, in: &$0) }
        add("third", 36) { Forge.wheel(Movement.third, spokes: 4, runes: 0, first: 0, dark: true, in: &$0) }
        add("fourth", 42) { Forge.wheel(Movement.fourth, spokes: 5, runes: 9, first: 4, in: &$0) }
        add("escape", 20) { Forge.wheel(Movement.escape, spokes: 3, runes: 0, first: 0, in: &$0) }
        add("balance", 42, Forge.balanceWheel)
        add("chapter", 138, Forge.chapter)
        add("ring", 156, Forge.ringWheel)
        add("corner", 62, Forge.cornerWheel)
        add("hour", 100) { Forge.sword(.hour, runes: 3, first: 1, in: &$0) }
        add("minute", 140) { Forge.sword(.minute, runes: 5, first: 0, in: &$0) }
        add("seconds", 20) { g in
            g.drawLayer { s in s.addFilter(.blur(radius: 2)); s.fill(Forge.circle(4), with: .color(Forge.energy)) }
            Forge.jewel(2.4, color: Forge.energy, in: &g)
        }
        add("pin", 14) { g in
            g.fill(Forge.circle(4.6), with: Forge.metal())
            g.stroke(Forge.circle(4.6), with: .color(Forge.shadow), lineWidth: 0.7)
            Forge.jewel(2.4, in: &g)
        }
        for hour in 1...12 {
            // Every third hour is larger, so the time reads at a glance.
            let height = hour % 3 == 0 ? 10.5 : 7.5
            add("rune\(hour)", 26) { Forge.carve(Forge.rune(hour - 1, in: CGRect(x: -height * 0.33, y: -height / 2, width: height * 0.66, height: height)), width: hour % 3 == 0 ? 1.5 : 1.05, in: &$0) }
        }
        let back = Canvas { g, _ in Forge.backplate(in: &g) }.frame(width: Movement.size.width, height: Movement.size.height)
        if let image = Self.render(back) { all["back"] = Part(name: "back", image: image, size: Movement.size.width) }
    }

    private mutating func add(_ name: String, _ size: Double, _ draw: @escaping (inout GraphicsContext) -> Void) {
        let view = Canvas { g, _ in
            g.translateBy(x: size / 2, y: size / 2)
            draw(&g)
        }.frame(width: size, height: size)
        if let image = Self.render(view) { all[name] = Part(name: name, image: image, size: size) }
    }

    private static func render(_ view: some View) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.4   // Sharp up to the largest watch.
        return renderer.cgImage
    }
}
#endif
