import SwiftUI

/// Two crossed swords over a brass gear with the clock's blue light inside. `flat` is for faces that tint complications: they keep
/// only how solid each point is, so the swords are cut out of the gear by a clear edge instead of by color.
struct ClockEmblem: View {
    let flat: Bool

    private static let pale = Color(red: 0.99, green: 0.86, blue: 0.6), brass = Color(red: 0.8, green: 0.56, blue: 0.26)
    private static let bronze = Color(red: 0.42, green: 0.25, blue: 0.11), shadow = Color(red: 0.1, green: 0.055, blue: 0.03)
    private static let energy = Color(red: 0.25, green: 0.93, blue: 0.86), ember = Color(red: 1, green: 0.42, blue: 0.08)

    var body: some View {
        // Drawn on a 100 × 100 board around 0,0.
        Canvas { g, size in
            let scale = min(size.width, size.height) / 100
            g.translateBy(x: size.width / 2, y: size.height / 2)
            g.scaleBy(x: scale, y: scale)
            gear(in: &g)
            for side in [-1.0, 1] {
                var s = g
                s.rotate(by: .degrees(side * 40))
                sword(in: &s)
            }
        }
    }

    private func circle(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }

    private func gear(in g: inout GraphicsContext) {
        let teeth = 12, step = 2 * Double.pi / Double(teeth)
        var shape = Path { p in
            for i in 0..<teeth {
                for (r, off) in [(39.0, -0.32), (48.5, -0.17), (48.5, 0.17), (39.0, 0.32)] {
                    let a = (Double(i) + off) * step, q = CGPoint(x: r * cos(a), y: r * sin(a))
                    if p.isEmpty { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            p.closeSubpath()
        }
        shape.addPath(circle(27))
        if flat {
            g.fill(shape, with: .color(.white.opacity(0.55)), style: FillStyle(eoFill: true))
            return
        }
        g.fill(circle(28), with: .radialGradient(Gradient(colors: [Self.energy, Color(red: 0, green: 0.42, blue: 0.46), Color(red: 0, green: 0.12, blue: 0.15)]), center: .zero, startRadius: 0, endRadius: 28))
        let metal = Gradient(colors: [Self.brass, Self.pale, Self.brass, Self.bronze, Self.brass, Self.pale, Self.brass, Self.bronze, Self.brass])
        g.fill(shape, with: .conicGradient(metal, center: .zero, angle: .degrees(-70)), style: FillStyle(eoFill: true))
        g.stroke(circle(27), with: .color(Self.shadow), lineWidth: 2)
        g.stroke(circle(33.5), with: .color(Self.shadow.opacity(0.6)), lineWidth: 1.6)
    }

    /// Point up, hilt down.
    private func sword(in g: inout GraphicsContext) {
        func shape(_ half: [(Double, Double)]) -> Path {
            Path { p in p.addLines((half + half.reversed().map { (-$0.0, $0.1) }).map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath() }
        }
        let blade = shape([(4.2, 20), (3.8, -22), (5.2, -34), (0, -47)]), hilt = shape([(4, 17), (12, 14), (13.5, 20), (5, 24), (2.8, 25), (2.8, 37), (5, 40), (3, 45), (0, 46)])
        var whole = blade; whole.addPath(hilt)
        let edge = StrokeStyle(lineWidth: flat ? 6 : 4.5, lineJoin: .round)
        if flat {
            var cut = g
            cut.blendMode = .destinationOut
            cut.stroke(whole, with: .color(.white), style: edge)
            g.fill(blade, with: .color(.white))
            g.fill(hilt, with: .color(.white))
            return
        }
        g.stroke(whole, with: .color(Self.shadow), style: edge)
        g.fill(blade, with: .linearGradient(Gradient(stops: [.init(color: Color(white: 0.68), location: 0.5), .init(color: .white, location: 0.5)]), startPoint: CGPoint(x: -5, y: 0), endPoint: CGPoint(x: 5, y: 0)))
        g.stroke(Path { $0.move(to: CGPoint(x: 0, y: -30)); $0.addLine(to: CGPoint(x: 0, y: 12)) }, with: .color(Self.ember), lineWidth: 1.8)
        g.fill(hilt, with: .linearGradient(Gradient(colors: [Self.pale, Self.brass]), startPoint: CGPoint(x: 0, y: 14), endPoint: CGPoint(x: 0, y: 46)))
    }
}
