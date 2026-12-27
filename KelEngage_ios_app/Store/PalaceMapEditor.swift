import SwiftUI

/// How grid squares land on the screen.
struct MapFit {
    var scale: CGFloat, origin: CGPoint

    init(_ rects: [PalaceRect], in size: CGSize, padding: CGFloat = 16) {
        let boxes = rects.map(\.box)
        guard let first = boxes.first, size.width > 2 * padding, size.height > 2 * padding else { scale = 20; origin = .init(x: padding, y: padding); return }
        let all = boxes.dropFirst().reduce(first) { $0.union($1) }
        scale = min((size.width - 2 * padding) / max(1, all.width), (size.height - 2 * padding) / max(1, all.height))
        origin = .init(x: size.width / 2 - all.midX * scale, y: size.height / 2 - all.midY * scale)
    }
    func frame(_ r: PalaceRect) -> CGRect {
        let b = r.box
        return .init(x: origin.x + b.minX * scale, y: origin.y + b.minY * scale, width: b.width * scale, height: b.height * scale)
    }
    /// Zooms around the middle of the view, then moves by `pan`.
    func zoomed(_ k: CGFloat, pan: CGSize, in size: CGSize) -> MapFit {
        var f = self
        f.scale = scale * k
        f.origin = .init(x: size.width / 2 + (origin.x - size.width / 2) * k + pan.width, y: size.height / 2 + (origin.y - size.height / 2) * k + pan.height)
        return f
    }
}

extension PalaceRect {
    var box: CGRect { .init(x: x ?? 0, y: y ?? 0, width: w ?? 4, height: h ?? 4) }
    /// Where a spot is in the room (NA.palaceSpots: a small cross).
    func point(_ spot: String) -> CGPoint {
        let b = box, d = max(0.35, min(b.width, b.height) * 0.22)
        return switch spot {
        case "up": .init(x: b.midX, y: b.midY - d)
        case "down": .init(x: b.midX, y: b.midY + d)
        case "right": .init(x: b.midX + d, y: b.midY)
        case "left": .init(x: b.midX - d, y: b.midY)
        default: .init(x: b.midX, y: b.midY)
        }
    }
}

enum RoomColor {
    static func of(_ type: String) -> Color {
        switch type { case "Hallway": .gray; case "Stairs": .orange; case "Outdoor": .green; default: .indigo }
    }
}

/// One floor's map with its changes, kept until they're saved or discarded (one per floor, so switching tabs loses nothing).
struct PalaceMapDraft: Equatable {
    var was: [String: PalaceRect]
    var rects: [String: PalaceRect]
    var undo: [[String: PalaceRect]] = []

    init(_ map: PalaceMap) {
        was = map.was ?? [:]
        rects = Self.rects(map)
    }

    var isChanged: Bool { !undo.isEmpty }

    /// The same changes after rooms were added to or removed from the floor. A room moved somewhere else keeps the place
    /// it had here as `was`, so the save is refused instead of writing over it.
    func following(_ map: PalaceMap) -> PalaceMapDraft {
        let fresh = Self.rects(map)
        func same(_ old: [String: PalaceRect]) -> [String: PalaceRect] { fresh.merging(old.filter { fresh[$0.key] != nil }) { $1 } }
        var d = self
        let known = Set(rects.keys)
        d.was = (map.was ?? [:]).filter { !known.contains($0.key) }.merging(was.filter { fresh[$0.key] != nil }) { $1 }
        d.rects = same(rects)
        d.undo = undo.map(same)
        return d
    }

    private static func rects(_ map: PalaceMap) -> [String: PalaceRect] {
        Dictionary(map.rooms.map { ($0.id, $0.rect) }, uniquingKeysWith: { $1 })
    }
}

/// The shown floor's map, in Card Palace's page: drag a room to place it (edges snap together), tap it to select it and
/// size it from a corner. Nothing is saved until Save Floor.
struct PalaceMapCard: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let map: PalaceMap
    let palace: String
    /// This floor's unsaved changes, if any.
    @Binding var draft: PalaceMapDraft?
    @Binding var selected: String?
    /// The rooms and view when the finger went down; the view stays still while a room moves.
    @State private var start: (rects: [String: PalaceRect], fit: MapFit)?
    @State private var fit: MapFit?
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var pinch: CGFloat = 1
    @State private var slide: CGSize = .zero
    @State private var problem: String?

    private var now: PalaceMapDraft { draft?.following(map) ?? PalaceMapDraft(map) }
    private var rects: [String: PalaceRect] { now.rects }
    private var ordered: [PalaceMap.Room] {
        let rects = rects
        return map.rooms.enumerated().sorted { a, b in
            (rects[a.element.id]?.z ?? Double(1000 + a.offset), a.offset) < (rects[b.element.id]?.z ?? Double(1000 + b.offset), b.offset)
        }.map(\.element)
    }

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in canvas(geo.size) }
                .frame(height: 360)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(alignment: .bottomTrailing) { zoomButtons }
            controls
        }
        .buttonStyle(.bordered)
        .padding(.vertical, 4)
        // A room added or removed shows the whole floor again.
        .onChange(of: map.rooms.map(\.id).sorted()) { if !now.isChanged { fit = nil } }
    }

    private func canvas(_ size: CGSize) -> some View {
        let base = start?.fit ?? (fit ?? MapFit(Array(rects.values), in: size)).zoomed(zoom * pinch, pan: .init(width: pan.width + slide.width, height: pan.height + slide.height), in: size)
        return ZStack(alignment: .topLeading) {
            Color(.systemGroupedBackground)
                .contentShape(.rect)
                .onTapGesture { selected = nil }
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global).onChanged { slide = $0.translation }.onEnded { _ in pan.width += slide.width; pan.height += slide.height; slide = .zero })
            ForEach(ordered) { room in
                if let rect = rects[room.id] { block(room, base.frame(rect), base) }
            }
            // Above every room, so it can be sized even when another covers it.
            if let selected, let rect = rects[selected] { handles(selected, base.frame(rect), base) }
        }
        .simultaneousGesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in
            zoom = min(8, max(0.4, zoom * pinch)); pinch = 1
        })
        .onChange(of: fit == nil, initial: true) { if fit == nil { fit = MapFit(Array(rects.values), in: size) } }
    }

    private func block(_ room: PalaceMap.Room, _ f: CGRect, _ base: MapFit) -> some View {
        let color = RoomColor.of(room.type)
        return RoundedRectangle(cornerRadius: 4)
            .fill(color.opacity(0.25))
            .background(Color(.systemBackground), in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected == room.id ? Color.accentColor : color, lineWidth: selected == room.id ? 3 : 1))
            .overlay { Text("\(room.n). \(room.name)").font(.caption).lineLimit(2).minimumScaleFactor(0.6).padding(3) }
            .frame(width: f.width, height: f.height)
            .contentShape(.rect)
            .onTapGesture { selected = room.id }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { drag(room.id, base, ["op": "move"], $0.translation) }
                .onEnded { _ in start = nil })
            .position(x: f.midX, y: f.midY)
            .accessibilityLabel("Room \(room.n), \(room.name)")
            .accessibilityAddTraits(selected == room.id ? [.isButton, .isSelected] : .isButton)
    }

    private func handles(_ id: String, _ f: CGRect, _ base: MapFit) -> some View {
        ForEach(["nw", "ne", "sw", "se"], id: \.self) { h in
            Circle().fill(Color.accentColor).frame(width: 16, height: 16)
                .frame(width: 44, height: 44).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag(id, base, ["op": "size", "handle": h], $0.translation) }
                    .onEnded { _ in start = nil })
                .position(x: h.hasSuffix("w") ? f.minX : f.maxX, y: h.hasPrefix("n") ? f.minY : f.maxY)
                .accessibilityHidden(true)
        }
    }

    private func drag(_ id: String, _ base: MapFit, _ arg: [String: String], _ by: CGSize) {
        if start == nil { start = (rects, base); edit { $0.undo.append($0.rects) } }
        guard let start else { return }
        change(id, arg, dx: by.width / start.fit.scale, dy: by.height / start.fit.scale, from: start.rects)
    }

    /// Asks the web's rules where the room lands.
    private func change(_ id: String, _ arg: [String: String], dx: Double = 0, dy: Double = 0, from: [String: PalaceRect]) {
        var a: [String: JSONValue] = arg.mapValues(JSONValue.string)
        a["id"] = .string(id); a["dx"] = .number(dx); a["dy"] = .number(dy); a["rects"] = JSONValue.from(from)
        guard let json = try? JSONEncoder().encode(a),
              let next = try? Rules.shared.derive("palaceMap", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                                  arg: String(decoding: json, as: UTF8.self), as: [String: PalaceRect].self) else { return }
        edit { $0.rects = next }
    }

    private func edit(_ change: (inout PalaceMapDraft) -> Void) {
        var d = now
        change(&d)
        draft = d
    }

    private func tap(_ op: String) {
        guard let selected, let room = map.rooms.first(where: { $0.id == selected }) else { return }
        edit { $0.undo.append($0.rects) }
        change(selected, ["op": op, "type": room.type], from: rects)
    }

    private var zoomButtons: some View {
        HStack(spacing: 6) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom = max(0.4, zoom / 1.5) }
            Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { zoom = 1; pan = .zero; fit = nil }
            Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom = min(8, zoom * 1.5) }
        }
        .labelStyle(.iconOnly)
        .background(.regularMaterial, in: .capsule)
        .padding(8)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Undo") { edit { if let last = $0.undo.popLast() { $0.rects = last } } }.disabled(!now.isChanged)
                Spacer()
                if selected != nil {
                    Button("Reset Shape") { tap("reset") }
                    Button("To Back") { tap("bottom") }
                    Button("To Front") { tap("top") }
                }
            }
            .font(.callout)
            if let problem { Text(problem).foregroundStyle(.red).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
            if now.isChanged {
                HStack {
                    Button("Discard Changes", role: .destructive) { draft = nil; problem = nil; selected = nil }
                    Spacer()
                    SaveFormButton(title: "Save Floor", problem: $problem) { .floorMap(map.id, now.rects, was: now.was, in: palace) } done: { _ in draft = nil }
                        .buttonStyle(.borderedProminent)
                        .disabled(save == nil)
                }
            } else {
                Text("Drag a room to place it. Tap one to size it from its corners. Drag the empty map to move around.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
