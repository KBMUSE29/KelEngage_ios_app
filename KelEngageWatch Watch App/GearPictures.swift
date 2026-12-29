#if DEBUG
import SwiftUI

/// Draws the 3D clock's pictures. After changing one, run the Watch app in the simulator with `-clockDemo -gearExport` and copy
/// `gear-*.png` from its Documents folder into Assets.xcassets/Gears. `poster` is a screenshot taken with `-gearPoster -gearTilt 0,0`.
enum GearPictures {
    static var all: [(name: String, image: CGImage?)] {
        let violet = Color(red: 0.6, green: 0.2, blue: 1), pale = Color(red: 0.9, green: 0.75, blue: 1)
        return [
            ("room", draw(CGSize(width: 128, height: 64)) { g, size in
                g.fill(all(size), with: .linearGradient(Gradient(colors: [Color(white: 0.5), Color(red: 0.62, green: 0.42, blue: 0.24), Color(red: 0.1, green: 0.06, blue: 0.04), .black]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                for x in [14.0, 50, 84, 112] { g.fill(Path(ellipseIn: CGRect(x: x, y: 12, width: 14, height: 18)), with: .color(Color(red: 1, green: 0.93, blue: 0.8))) }
            }),
            // A bolt's cross-section, a flame's, and a soft round light, side by side.
            ("glow", draw(CGSize(width: 128, height: 64)) { g, size in
                let glow = Color(red: 0.05, green: 0.26, blue: 0.42), hot = Color(red: 0.45, green: 0.9, blue: 1)
                g.fill(all(size), with: .color(.black))
                g.fill(Path(CGRect(x: 0, y: 0, width: 32, height: 64)), with: .linearGradient(Gradient(stops: [(0, Color.black), (0.28, glow), (0.42, hot), (0.5, .white), (0.58, hot), (0.72, glow), (1, .black)].map { .init(color: $0.1, location: $0.0) }), startPoint: .zero, endPoint: CGPoint(x: 32, y: 0)))
                g.fill(Path(CGRect(x: 32, y: 0, width: 32, height: 64)), with: .linearGradient(Gradient(colors: [.black, Color(white: 0.45), .white, Color(white: 0.45), .black]), startPoint: CGPoint(x: 32, y: 0), endPoint: CGPoint(x: 64, y: 0)))
                g.fill(Path(CGRect(x: 64, y: 0, width: 64, height: 64)), with: .radialGradient(Gradient(stops: [(0, 1), (0.15, 0.72), (0.4, 0.27), (0.7, 0.06), (0.95, 0)].map { .init(color: Color(white: $0.1), location: $0.0) }), center: CGPoint(x: 96, y: 32), startRadius: 0, endRadius: 32))
            }),
            ("none", plain(.black)), ("heart", plain(Color(red: 0.55, green: 0.04, blue: 0.03))), ("heart-fire", plain(Color(red: 0.95, green: 0.16, blue: 0.07))), ("heart-glass", draw(CGSize(width: 96, height: 96)) { g, size in
                // Lit from inside, darker at the edge, with a shine on its upper left.
                g.fill(all(size), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.2, blue: 0.22), Color(red: 0.92, green: 0.03, blue: 0.09), Color(red: 0.45, green: 0, blue: 0.05)]), center: CGPoint(x: 48, y: 42), startRadius: 4, endRadius: 46))
                g.addFilter(.blur(radius: 1.2))
                g.stroke(Path { $0.addArc(center: CGPoint(x: 33, y: 33), radius: 15, startAngle: .degrees(170), endAngle: .degrees(265), clockwise: false) }, with: .color(Color(red: 1, green: 0.86, blue: 0.86)), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                g.fill(Path(ellipseIn: CGRect(x: 63, y: 20, width: 9, height: 5)), with: .color(Color(red: 1, green: 0.75, blue: 0.75).opacity(0.8)))
            }), ("silver", plain(Color(red: 0.36, green: 0.38, blue: 0.44))), ("star", plain(Color(red: 1, green: 0.9, blue: 0.65))),
            ("brass", draw(CGSize(width: 150, height: 150)) { g, size in
                metal(brass, 75, seed: 40, &g, size)
                for r in [22.0, 40, 58, 66] { g.stroke(Forge.circle(r), with: .color(Forge.shadow.opacity(0.35)), lineWidth: 0.7) }
            }),
            ("ring", face(GearClock.ring, brass) { w, g in
                for i in 0..<48 { var h = g; h.rotate(by: .degrees(Double(i) * 7.5)); h.fill(Forge.circle(0.8, at: CGPoint(x: w.rim + 1.2, y: 0)), with: .color(Forge.shadow)) }
                runes(w, 24, 0.75, &g)
            }), ("ring-runes", fire(GearClock.ring) { runes($0, 24, 0.75, &$1) }),
            ("great", face(GearClock.great, brass) { runes($0, 18, 1.8, &$1) }), ("great-runes", fire(GearClock.great) { runes($0, 18, 1.8, &$1) }),
            ("second", face(GearClock.second, brass) { runes($0, 10, 0.9, &$1) }), ("second-runes", fire(GearClock.second) { runes($0, 10, 0.9, &$1) }),
            ("violet", face(GearClock.corners[3], Color(red: 0.3, green: 0.2, blue: 0.44)) { runes($0, 9, 0.9, &$1) }),
            ("violet-runes", fire(GearClock.corners[3]) { runes($0, 9, 0.9, &$1, violet, pale) }),
            ("hours", draw(CGSize(width: 136, height: 136)) { g, size in metal(Color(red: 0.2, green: 0.15, blue: 0.13), 68, seed: 12, &g, size) }),
            ("hours-runes", draw(CGSize(width: 136, height: 136)) { g, size in
                g.fill(all(size), with: .color(.black)); g.translateBy(x: 68, y: 68)
                for h in 1...12 {
                    let a = Double(h) / 12 * 2 * .pi, tall = h % 3 == 0 ? 10.5 : 7.8, c = CGPoint(x: GearClock.hours * sin(a), y: -GearClock.hours * cos(a))
                    Forge.carve(Forge.rune(h - 1, in: CGRect(x: c.x - tall * 0.33, y: c.y - tall / 2, width: tall * 0.66, height: tall)), width: h % 3 == 0 ? 1.5 : 1.1, in: &g)
                }
            }),
            ("hour", ClockParts.shared.all["hour"]?.image), ("minute", ClockParts.shared.all["minute"]?.image),
            ("hour-steel", draw(CGSize(width: 100, height: 100)) { sword(.hour, runes: 3, first: 1, &$0, $1) }),
            ("minute-steel", draw(CGSize(width: 140, height: 140)) { sword(.minute, runes: 5, first: 0, &$0, $1) }),
            ("orb", draw(CGSize(width: 64, height: 32)) { g, size in
                var dice = Forge.Dice(8)
                g.fill(all(size), with: .color(Color(red: 0.25, green: 0.65, blue: 0.95)))
                g.addFilter(.blur(radius: 1.6))
                for _ in 0..<26 {
                    let x = dice.roll(0, 64), y = dice.roll(0, 32), w = dice.roll(3, 10), c = dice.roll(0, 1) > 0.5 ? Color.white : Color(red: 0.05, green: 0.25, blue: 0.6)
                    for wrap in [-64.0, 0, 64] { g.fill(Path(ellipseIn: CGRect(x: x + wrap, y: y, width: w, height: w * 0.35)), with: .color(c.opacity(0.7))) }
                }
            }),
            ("egg", draw(CGSize(width: 128, height: 96)) { g, size in
                g.fill(all(size), with: .color(Color(red: 0.05, green: 0.02, blue: 0.02)))
                scales { p, luck in
                    g.fill(p, with: .linearGradient(Gradient(colors: [Color(red: 0.5 + 0.14 * luck, green: 0.16, blue: 0.09), Color(red: 0.16, green: 0.05, blue: 0.05)]), startPoint: CGPoint(x: 0, y: p.boundingRect.maxY), endPoint: CGPoint(x: 0, y: p.boundingRect.minY)))
                    g.stroke(p, with: .color(Color(red: 0.75, green: 0.45, blue: 0.25).opacity(0.6)), lineWidth: 0.6)
                }
            }),
            // The fire that shows between the scales, in some more than in others.
            ("egg-fire", draw(CGSize(width: 128, height: 96)) { g, size in
                g.fill(all(size), with: .color(.black))
                scales { p, luck in
                    guard luck > 0.35 else { return }
                    g.drawLayer { $0.addFilter(.blur(radius: 1.6)); $0.stroke(p, with: .color(Forge.ember.opacity(luck)), lineWidth: 3) }
                    g.stroke(p, with: .color(Forge.hot.opacity(luck)), lineWidth: 0.4 + luck)
                }
            }),
        ]
    }

    static func export() {
        guard ProcessInfo.processInfo.arguments.contains("-gearExport") else { return }
        for (name, image) in all { if let image { try? UIImage(cgImage: image).pngData()?.write(to: URL.documentsDirectory.appending(path: "gear-\(name).png")) } }
    }

    private static let brass = Color(red: 0.84, green: 0.6, blue: 0.31)
    private static func all(_ size: CGSize) -> Path { Path(CGRect(origin: .zero, size: size)) }
    private static func plain(_ color: Color) -> CGImage? { draw(CGSize(width: 4, height: 4)) { $0.fill(all($1), with: .color(color)) } }

    /// Fills with old metal, marked by the years, and puts 0,0 in the middle.
    private static func metal(_ color: Color, _ reach: Double, seed: Int, _ g: inout GraphicsContext, _ size: CGSize) {
        g.fill(all(size), with: .color(color))
        g.translateBy(x: reach, y: reach)
        Forge.age(Forge.circle(reach * 1.4), radius: reach, seed: seed, in: &g)
    }

    /// Pictures are at most 150 points wide: larger wheels are drawn smaller and spread over the wheel.
    private static func board(_ w: GearWheel) -> (reach: Double, scale: Double) { let r = w.cog.radius + w.tooth; return (min(75, r), min(1, 75 / r)) }

    private static func face(_ w: GearWheel, _ color: Color, _ marks: @escaping (GearWheel, inout GraphicsContext) -> Void) -> CGImage? {
        let (reach, scale) = board(w)
        return draw(CGSize(width: reach * 2, height: reach * 2)) { g, size in metal(color, reach, seed: w.cog.teeth, &g, size); g.scaleBy(x: scale, y: scale); marks(w, &g) }
    }

    private static func fire(_ w: GearWheel, _ marks: @escaping (GearWheel, inout GraphicsContext) -> Void) -> CGImage? {
        let (reach, scale) = board(w)
        return draw(CGSize(width: reach * 2, height: reach * 2)) { g, size in g.fill(all(size), with: .color(.black)); g.translateBy(x: reach, y: reach); g.scaleBy(x: scale, y: scale); marks(w, &g) }
    }

    private static func runes(_ w: GearWheel, _ count: Int, _ width: Double, _ g: inout GraphicsContext, _ color: Color = Forge.ember, _ core: Color = Forge.hot) {
        let band = w.root - w.rim, tall = band * 0.72, r = w.root - band / 2 + 0.4
        for i in 0..<count {
            var h = g
            h.rotate(by: .radians(Double(i) / Double(count) * 2 * .pi))
            Forge.carve(Forge.rune(count + i * 5, in: CGRect(x: -tall * 0.32, y: -r - tall / 2, width: tall * 0.64, height: tall)), width: width, in: &h, color: color, core: core)
        }
    }

    private static func sword(_ shape: Sword, runes: Int, first: Int, _ g: inout GraphicsContext, _ size: CGSize) {
        // Metal beyond the edges too, so no gap shows where the shape is a little wider.
        g.fill(all(size), with: .color(Color(red: 0.4, green: 0.42, blue: 0.7)))
        g.translateBy(x: size.width / 2, y: size.height / 2)
        Forge.sword(shape, runes: runes, first: first, in: &g)
    }

    /// Rows of scales that wrap around, each with its own luck from 0 to 1.
    private static func scales(_ each: (Path, Double) -> Void) {
        let across = 12, down = 11, w = 128.0 / Double(across), h = 96.0 / Double(down)
        for row in 0...down {
            var dice = Forge.Dice(row * 31 + 5)
            let luck = (0..<across).map { _ in dice.roll(0, 1) }
            for i in -1...across {
                let x = (Double(i) + (row % 2 == 0 ? 0 : 0.5)) * w, y = Double(row) * h
                each(Path { p in
                    p.move(to: CGPoint(x: x, y: y + h * 0.4))
                    p.addQuadCurve(to: CGPoint(x: x + w / 2, y: y - h * 0.9), control: CGPoint(x: x, y: y - h * 0.4)); p.addQuadCurve(to: CGPoint(x: x + w, y: y + h * 0.4), control: CGPoint(x: x + w, y: y - h * 0.4))
                    p.closeSubpath()
                }, luck[(i + across) % across])
            }
        }
    }

    private static func draw(_ size: CGSize, _ paint: @escaping (inout GraphicsContext, CGSize) -> Void) -> CGImage? {
        let renderer = ImageRenderer(content: Canvas { g, s in paint(&g, s) }.frame(width: size.width, height: size.height))
        renderer.scale = 2.4
        return renderer.cgImage
    }
}
#endif
