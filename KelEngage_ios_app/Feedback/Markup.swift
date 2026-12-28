import SwiftUI
import UIKit

/// One thing drawn on a picture. Points are fractions of the picture, so they fit it at any size.
struct Mark: Equatable, Identifiable {
    enum Tool: String, CaseIterable {
        case pen, arrow, box, move, text
        var label: String {
            switch self { case .pen: "Draw"; case .arrow: "Arrow"; case .box: "Box"; case .move: "Move"; case .text: "Text" }
        }
        var symbol: String {
            switch self {
            case .pen: "pencil.tip"; case .arrow: "arrow.up.right"; case .box: "rectangle"
            case .move: "arrow.up.and.down.and.arrow.left.and.right"; case .text: "character.textbox"
            }
        }
        var help: String {
            switch self {
            case .pen: "Draw with your finger"
            case .arrow: "Drag from the start to where it points"
            case .box: "Drag a box around something"
            case .move: "Drag a box around a button, then drag the box to where it should go"
            case .text: "Tap where the words go"
            }
        }
    }
    enum Ink: String, CaseIterable {
        case red, blue, green, yellow
        var color: UIColor {
            switch self { case .red: .systemRed; case .blue: .systemBlue; case .green: .systemGreen; case .yellow: .systemYellow }
        }
    }
    let id = UUID()
    var tool: Tool
    var color = Ink.red
    /// Box and Move: two corners. Move adds the middle of the new place once it's dragged there.
    var points: [CGPoint]
    var text = ""

    static func == (a: Mark, b: Mark) -> Bool { a.id == b.id && a.points == b.points && a.text == b.text }

    /// The box, in fractions.
    var frame: CGRect {
        guard points.count > 1 else { return .zero }
        let a = points[0], b = points[1]
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    var movedFrame: CGRect? {
        guard tool == .move, points.count > 2 else { return nil }
        let f = frame
        return CGRect(x: points[2].x - f.width / 2, y: points[2].y - f.height / 2, width: f.width, height: f.height)
    }
}

enum Markup {
    /// The picture with its marks drawn in.
    static func flatten(_ image: UIImage, _ marks: [Mark]) -> UIImage {
        guard !marks.isEmpty else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
            draw(marks, over: image, size: image.size)
        }
    }

    /// Into the current UIKit context, the same on screen as in the picture that's sent.
    static func draw(_ marks: [Mark], over image: UIImage, size: CGSize) {
        let width = max(2, min(size.width, size.height) * 0.011)
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height) }
        func stroke(_ path: UIBezierPath, _ color: UIColor, dashed: Bool = false) {
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            // A light edge keeps it readable on any background.
            path.lineWidth = width * 1.8
            UIColor.white.withAlphaComponent(0.7).setStroke()
            path.stroke()
            path.lineWidth = width
            if dashed { path.setLineDash([width * 2.5, width * 2.5], count: 2, phase: 0) }
            color.setStroke()
            path.stroke()
        }
        func arrow(_ a: CGPoint, _ b: CGPoint, _ color: UIColor) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1 else { return }
            let angle = atan2(b.y - a.y, b.x - a.x), head = min(width * 5, length * 0.6)
            let path = UIBezierPath()
            path.move(to: a)
            path.addLine(to: b)
            for side in [-1.0, 1.0] {
                path.move(to: b)
                path.addLine(to: CGPoint(x: b.x - head * cos(angle + side * .pi / 6), y: b.y - head * sin(angle + side * .pi / 6)))
            }
            stroke(path, color)
        }
        for mark in marks {
            let color = mark.color.color
            switch mark.tool {
            case .pen:
                guard let first = mark.points.first else { continue }
                let path = UIBezierPath()
                path.move(to: at(first))
                if mark.points.count == 1 { path.addLine(to: at(first)) }
                for p in mark.points.dropFirst() { path.addLine(to: at(p)) }
                stroke(path, color)
            case .arrow:
                if let a = mark.points.first, let b = mark.points.last { arrow(at(a), at(b), color) }
            case .box:
                stroke(UIBezierPath(roundedRect: rect(mark.frame), cornerRadius: width * 2), color)
            case .move:
                let from = rect(mark.frame)
                guard let to = mark.movedFrame.map(rect) else {
                    stroke(UIBezierPath(rect: from), color, dashed: true)
                    continue
                }
                UIColor.systemGray.withAlphaComponent(0.75).setFill()
                UIBezierPath(rect: from).fill()
                stroke(UIBezierPath(rect: from), color, dashed: true)
                // The same piece of the screen, in its new place.
                if let ctx = UIGraphicsGetCurrentContext() {
                    ctx.saveGState()
                    ctx.clip(to: to)
                    image.draw(in: CGRect(x: to.minX - from.minX, y: to.minY - from.minY, width: size.width, height: size.height))
                    ctx.restoreGState()
                }
                stroke(UIBezierPath(rect: to), color)
                if !from.intersects(to) { arrow(CGPoint(x: from.midX, y: from.midY), edge(of: to, toward: CGPoint(x: from.midX, y: from.midY)), color) }
            case .text:
                guard let p = mark.points.first else { continue }
                let font = UIFont.systemFont(ofSize: max(11, min(size.width, size.height) * 0.042), weight: .semibold), pad = font.pointSize * 0.4
                let words = NSAttributedString(string: mark.text, attributes: [.font: font, .foregroundColor: mark.color == .yellow ? UIColor.black : .white])
                let limit = CGSize(width: size.width * 0.7, height: size.height)
                let need = words.boundingRect(with: limit, options: [.usesLineFragmentOrigin], context: nil).integral.size
                // Kept inside the picture.
                let x = min(max(at(p).x, pad), max(pad, size.width - need.width - pad * 2)), y = min(max(at(p).y, pad), max(pad, size.height - need.height - pad * 2))
                let label = CGRect(x: x, y: y, width: need.width + pad * 2, height: need.height + pad * 2)
                color.setFill()
                UIBezierPath(roundedRect: label, cornerRadius: pad).fill()
                words.draw(with: label.insetBy(dx: pad, dy: pad), options: [.usesLineFragmentOrigin], context: nil)
            }
        }
    }

    /// Where a line from the middle of `r` toward `p` leaves it, so an arrow stops at the edge.
    private static func edge(of r: CGRect, toward p: CGPoint) -> CGPoint {
        let dx = p.x - r.midX, dy = p.y - r.midY
        let k = min(dx == 0 ? .infinity : r.width / 2 / abs(dx), dy == 0 ? .infinity : r.height / 2 / abs(dy), 1)
        return CGPoint(x: r.midX + dx * k, y: r.midY + dy * k)
    }
}

/// Draw on a picture of a screen: pen, arrows, boxes, words, and Move, which drags a piece of the screen somewhere else.
struct MarkupEditor: View {
    let image: UIImage
    let done: (UIImage) -> Void
    let cancel: () -> Void

    @State private var marks: [Mark] = []
    @State private var undone: [[Mark]] = []
    @State private var tool = Mark.Tool.arrow
    @State private var ink = Mark.Ink.red
    @State private var isDragging = false
    /// How far from the middle of the piece the finger went down (Move's second drag).
    @State private var grip: CGSize?
    @State private var textAt: CGPoint?
    @State private var words = ""
    @State private var askDiscard = false
    private let voice = VoiceNote.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                picture
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal)
                Text(voice.isOn ? (voice.words.isEmpty ? "Listening…" : voice.words) : voice.problem ?? tool.help).font(.footnote).lineLimit(3).truncationMode(.head).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.horizontal)
                tools
            }
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Mark Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if marks.isEmpty { cancel() } else { askDiscard = true } } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { if let last = undone.popLast() { marks = last } }.disabled(undone.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done(Markup.flatten(image, marks)) } }
            }
            .confirmationDialog("Discard what you drew?", isPresented: $askDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: cancel)
            }
            .alert("Add Words", isPresented: Binding(get: { textAt != nil }, set: { if !$0 { textAt = nil } })) {
                TextField("Say what should change", text: $words)
                Button("Add") {
                    let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let p = textAt, !text.isEmpty { remember(); marks.append(Mark(tool: .text, color: ink, points: [p], text: String(text.prefix(140)))) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled()
    }

    private var picture: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { geo in
                    Canvas { context, size in
                        context.withCGContext { cg in
                            UIGraphicsPushContext(cg)
                            Markup.draw(marks, over: image, size: size)
                            UIGraphicsPopContext()
                        }
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag($0, in: geo.size) }
                        .onEnded { value in drag(value, in: geo.size); end(value, in: geo.size) })
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .accessibilityElement()
            .accessibilityLabel("Picture of the screen, \(marks.count) marks")
    }

    private var tools: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(Mark.Tool.allCases, id: \.self) { t in
                    Button { tool = t } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.symbol).font(.title3).frame(height: 24)
                            Text(t.label).font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(tool == t ? Color.accentColor : .primary)
                        .background(tool == t ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(t.help)
                    .accessibilityAddTraits(tool == t ? .isSelected : [])
                }
            }
            HStack(spacing: 12) {
                ForEach(Mark.Ink.allCases, id: \.self) { c in
                    Button { ink = c } label: {
                        Circle().fill(Color(c.color)).frame(width: 28, height: 28)
                            .padding(4)
                            .overlay { Circle().strokeBorder(ink == c ? Color.primary : .clear, lineWidth: 2) }
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.rawValue.capitalized)
                    .accessibilityAddTraits(ink == c ? .isSelected : [])
                }
                Spacer()
                Button(voice.isOn ? "Stop" : "Record Voice", systemImage: voice.isOn ? "stop.fill" : "mic") {
                    if voice.isOn { Task { await voice.stop() } } else { voice.start() }
                }
                .buttonStyle(.bordered)
                .tint(voice.isOn ? .red : .accentColor)
                .disabled(voice.phase == .finishing)
            }
        }
        .padding(.horizontal)
    }

    private func remember() { undone.append(marks) }

    private func drag(_ value: DragGesture.Value, in size: CGSize) {
        func fraction(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x / size.width, 0), 1), y: min(max(p.y / size.height, 0), 1)) }
        guard tool != .text, size.width > 0, size.height > 0 else { return }
        let start = fraction(value.startLocation), now = fraction(value.location)
        if !isDragging {
            isDragging = true
            remember()
            if tool == .move, let last = marks.last, last.tool == .move {
                // The piece as it is now, a little bigger so small buttons are easy to grab.
                let piece = last.movedFrame ?? last.frame
                if piece.insetBy(dx: -0.03, dy: -0.015).contains(start) {
                    grip = CGSize(width: start.x - piece.midX, height: start.y - piece.midY)
                    return
                }
            }
            marks.append(Mark(tool: tool, color: ink, points: tool == .pen ? [start] : [start, now]))
            return
        }
        guard let i = marks.indices.last else { return }
        if let grip {
            let middle = CGPoint(x: now.x - grip.width, y: now.y - grip.height)
            if marks[i].points.count > 2 { marks[i].points[2] = middle } else { marks[i].points.append(middle) }
        } else if tool == .pen {
            marks[i].points.append(now)
        } else {
            marks[i].points[1] = now
        }
    }

    private func end(_ value: DragGesture.Value, in size: CGSize) {
        if tool == .text {
            words = ""
            textAt = CGPoint(x: min(max(value.location.x / size.width, 0), 1), y: min(max(value.location.y / size.height, 0), 1))
            return
        }
        // A tap that drew nothing leaves nothing behind.
        if grip == nil, tool != .pen, hypot(value.translation.width, value.translation.height) < 8, let before = undone.popLast() { marks = before }
        isDragging = false
        grip = nil
    }
}
