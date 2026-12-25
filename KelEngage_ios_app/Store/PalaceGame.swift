import SwiftUI

/// What `KEPhone.palaceDeal` returns: a shuffled deck on the palace's spots.
struct PalaceDeal: Decodable {
    struct Card: Decodable, Identifiable, Equatable {
        let room: String, room_name: String, floor: String, spot: String
        let card: String, short: String, name: String, red: Bool, order: Int, character: String, scene: String
        var id: String { card }
        var key: String { room + "|" + spot }
    }
    let palace: String, level: Int, timed: Bool, practice: String?
    /// The deal as the rules made it, to score it with.
    let deal: JSONValue
    let cards: [Card]
    let floors: [PalaceMap]
}

struct PalaceResult: Decodable {
    struct Room: Decodable, Identifiable { let id: String, name: String, right: Int, of: Int }
    let right: Int, wrong: Int, missed: Int, of: Int
    let rooms: [Room]
    let weak: String?
    /// Before this run.
    let best: Int, best_time: Double?
    let next: Int?
}

/// One run: learn the cards, place them from memory, see the score (palace-game.js).
@Observable
final class PalaceGame: Identifiable {
    enum Phase { case learn, recall, score }
    private(set) var deal: PalaceDeal
    private(set) var phase = Phase.learn
    private(set) var i = 0
    /// "room|spot" → card.
    private(set) var placed: [String: String] = [:]
    var pick: String?
    private(set) var before: [String: String]?
    private(set) var result: PalaceResult?
    private(set) var seconds = 0
    private(set) var pausedAt: Date?
    @ObservationIgnored private var started: Date
    @ObservationIgnored private var paused: TimeInterval = 0

    init(deal: PalaceDeal, now: Date = .now) {
        self.deal = deal
        started = now
    }

    static func deal(copy: StoreCopy, level: Int? = nil, room: String? = nil, seed: String = UUID().uuidString) -> PalaceDeal? {
        var arg: [String: JSONValue] = ["seed": .string(seed)]
        if let level { arg["level"] = .number(Double(level)) }
        if let room { arg["room"] = .string(room) }
        guard let json = try? JSONEncoder().encode(arg) else { return nil }
        return (try? Rules.shared.derive("palaceDeal", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                         arg: String(decoding: json, as: UTF8.self), as: PalaceDeal?.self)) ?? nil
    }
    static func start(copy: StoreCopy) -> PalaceGame? { deal(copy: copy).map { PalaceGame(deal: $0) } }

    /// Another run in the same screen.
    func restart(_ deal: PalaceDeal, now: Date = .now) {
        self.deal = deal
        phase = .learn; i = 0; placed = [:]; pick = nil; before = nil; result = nil; seconds = 0; pausedAt = nil
        started = now; paused = 0
    }

    var card: PalaceDeal.Card { deal.cards[i] }
    var isLast: Bool { i == deal.cards.count - 1 }
    func step(_ d: Int) { i = min(max(0, i + d), deal.cards.count - 1) }
    /// To the first card of the next or previous room.
    func stepRoom(_ d: Int) {
        let starts = deal.cards.indices.filter { $0 == 0 || deal.cards[$0 - 1].room != deal.cards[$0].room }
        let k = (starts.lastIndex { $0 <= i } ?? 0) + d
        i = starts[min(max(0, k), starts.count - 1)]
    }

    func recall() { phase = .recall }
    var left: [PalaceDeal.Card] {
        let used = Set(placed.values)
        return deal.cards.filter { !used.contains($0.card) }.sorted { $0.order < $1.order }
    }
    /// A card already placed moves; a filled spot gives its card back.
    func place(_ card: String, at key: String) {
        guard phase == .recall, pausedAt == nil, deal.cards.contains(where: { $0.key == key }), deal.cards.contains(where: { $0.card == card }) else { return }
        before = placed
        placed = placed.filter { $0.value != card }
        placed[key] = card
        pick = nil
    }
    func tapSpot(_ key: String) {
        guard phase == .recall, pausedAt == nil else { return }
        if let pick { place(pick, at: key) } else if placed[key] != nil { before = placed; placed[key] = nil }
    }
    func undoLast() { if let before { placed = before; self.before = nil; pick = nil } }
    func clear(room: String) { before = placed; placed = placed.filter { !$0.key.hasPrefix(room + "|") }; pick = nil }

    func elapsed(_ now: Date = .now) -> Int { max(0, Int(((pausedAt ?? now).timeIntervalSince(started) - paused).rounded())) }
    func pause(_ now: Date = .now) { if phase == .recall, pausedAt == nil { pausedAt = now; pick = nil } }
    func resume(_ now: Date = .now) { if let p = pausedAt { paused += now.timeIntervalSince(p); pausedAt = nil } }

    func check(copy: StoreCopy, now: Date = .now) -> Bool {
        guard phase == .recall, pausedAt == nil else { return false }
        var arg: [String: JSONValue] = ["deal": deal.deal, "placed": JSONValue.from(placed) ?? .object([:]), "level": .number(Double(deal.level))]
        if deal.practice != nil { arg["practice"] = .bool(true) }
        guard let json = try? JSONEncoder().encode(arg),
              let r = try? Rules.shared.derive("palaceResult", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                               arg: String(decoding: json, as: UTF8.self), as: PalaceResult.self) else { return false }
        seconds = elapsed(now)
        result = r
        phase = .score
        return true
    }
    /// The finished run, to save; a practice isn't kept.
    var run: StoreCopy.Save? {
        guard phase == .score, deal.practice == nil else { return nil }
        return .palaceRun(level: deal.level, deal: deal.deal, placed: placed, seconds: seconds, date: ISO8601.localDay(), in: deal.palace)
    }

    static func time(_ s: Int) -> String { "\(s / 60):" + String(format: "%02d", s % 60) }
}

struct PalaceGameView: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @Bindable var game: PalaceGame
    @State private var floor: String?
    /// The map shows just this room, so its spots are easy to tap.
    @State private var room: String?
    @State private var leaving = false
    @State private var saved: String?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if game.pausedAt != nil {
                    ContentUnavailableView {
                        Label("Paused", systemImage: "pause.circle")
                    } description: {
                        Text("The clock is stopped and the map is hidden.")
                    } actions: {
                        Button("Resume") { game.resume() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    switch game.phase {
                    case .learn: learn
                    case .recall: recall
                    case .score: score
                    }
                }
            }
            .padding()
            .navigationTitle(game.deal.practice == nil ? "Level \(game.deal.level) · \(game.deal.cards.count) Cards" : "Practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(game.phase == .score ? "Done" : "Quit") { if game.phase == .score { dismiss() } else { leaving = true } }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if game.deal.timed, game.phase != .score {
                        TimelineView(.periodic(from: .now, by: 1)) { Text(PalaceGame.time(game.elapsed($0.date))).monospacedDigit() }
                    }
                    if game.phase == .recall, game.pausedAt == nil { Button("Pause", systemImage: "pause") { game.pause() } }
                }
            }
            .confirmationDialog("Quit this run?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Quit", role: .destructive) { dismiss() }
            } message: {
                Text("It isn't saved.")
            }
        }
    }

    // MARK: Learn

    @ViewBuilder private var learn: some View {
        let c = game.card
        ProgressView(value: Double(game.i + 1), total: Double(game.deal.cards.count))
            .accessibilityLabel("Card \(game.i + 1) of \(game.deal.cards.count)")
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                Text(c.short).font(.system(size: 40, weight: .bold)).foregroundStyle(c.red ? .red : .primary)
                    .frame(width: 84, height: 112).background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                    .accessibilityLabel(c.name)
                VStack(alignment: .leading, spacing: 6) {
                    Text(c.scene).font(.headline)
                    Text("\(c.room_name) · \(c.spot)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 120, maxHeight: 170)
        if let map = game.deal.floors.first(where: { $0.id == c.floor }) { GameMap(game: game, map: map, room: nil) }
        HStack {
            Button("Previous Room", systemImage: "chevron.backward.2") { game.stepRoom(-1) }.labelStyle(.iconOnly)
            Button("Back") { game.step(-1) }.disabled(game.i == 0)
            Spacer()
            Button("Next") { game.step(1) }.disabled(game.isLast)
            Button("Next Room", systemImage: "chevron.forward.2") { game.stepRoom(1) }.labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        Button { game.recall() } label: { Text(game.isLast ? "Recall" : "Ready: Recall Now").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).controlSize(.large)
    }

    // MARK: Recall

    @ViewBuilder private var recall: some View {
        let shown = game.deal.floors.first { $0.id == floor } ?? game.deal.floors.first
        Text(game.pick.flatMap { p in game.deal.cards.first { $0.card == p } }.map { "Now tap the spot for the \($0.name)." }
             ?? "Tap a card, then its spot. Tap a filled spot to take its card back.")
            .font(.callout).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if game.left.isEmpty { Text("All placed.").foregroundStyle(.secondary) }
                ForEach(game.left) { c in
                    Button { game.pick = game.pick == c.card ? nil : c.card } label: {
                        Text(c.short).font(.title3.bold()).foregroundStyle(c.red ? .red : .primary)
                            .frame(minWidth: 46, minHeight: 56)
                            .background(game.pick == c.card ? Color.accentColor.opacity(0.3) : Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .draggable(c.card)
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(game.pick == c.card ? .isSelected : [])
                }
            }
        }
        .frame(height: 60)
        if game.deal.floors.count > 1 {
            Picker("Floor", selection: Binding(get: { shown?.id ?? "" }, set: { floor = $0; room = nil })) { ForEach(game.deal.floors) { Text($0.name).tag($0.id) } }
                .pickerStyle(.segmented)
        }
        if let shown {
            GameMap(game: game, map: shown, room: room)
            rooms(on: shown)
        }
        HStack {
            Button("Undo") { game.undoLast() }.disabled(game.before == nil).buttonStyle(.bordered)
            Button {
                if game.check(copy: copy) { keep() } else { problem = "The run couldn't be scored. Try again." }
            } label: {
                Text("Check · \(game.placed.count) of \(game.deal.cards.count) Placed").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        if let problem { Text(problem).foregroundStyle(.red) }
    }

    /// Each room in play with the cards left to place; tapping one zooms the map to it.
    private func rooms(on map: PalaceMap) -> some View {
        let cards = game.deal.cards.filter { $0.floor == map.id }
        let ids = cards.map(\.room).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(ids, id: \.self) { id in
                    let mine = cards.filter { $0.room == id }, left = mine.filter { game.placed[$0.key] == nil }.count
                    Button("\(mine.first?.room_name ?? "") · \(left == 0 ? "done" : "\(left) left")") { withAnimation { room = room == id ? nil : id } }
                        .tint(room == id ? .accentColor : .secondary)
                        .contextMenu { if left < mine.count { Button("Clear This Room", systemImage: "arrow.uturn.backward") { game.clear(room: id) } } }
                        .accessibilityHint(room == id ? "Shows the whole floor" : "Zooms the map to this room")
                }
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: Score

    @ViewBuilder private var score: some View {
        if let r = game.result {
            let practice = game.deal.practice != nil, perfect = r.right == r.of
            List {
                Section {
                    Text(perfect ? "Perfect: every card on its spot." : "\(r.right) of \(r.of) on the right spot.").font(.title3.bold())
                    if !practice, r.best > 0, r.right > r.best { Label("New best", systemImage: "star.fill").foregroundStyle(.orange) }
                    if !practice, perfect, let t = r.best_time, Double(game.seconds) < t { Label("New best time", systemImage: "timer").foregroundStyle(.orange) }
                    LabeledContent("Out of order", value: "\(r.wrong)")
                    LabeledContent("Missed", value: "\(r.missed)")
                    LabeledContent("Time", value: PalaceGame.time(game.seconds) + (r.best_time.map { " · best \(PalaceGame.time(Int($0)))" } ?? ""))
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else if practice { Text("Practice run: not saved, and it doesn't count toward levels or bests.") } else if let saved { Text(saved) }
                }
                Section("By Room") {
                    ForEach(r.rooms) { x in LabeledContent(x.name, value: "\(x.right) of \(x.of)").foregroundStyle(x.right < x.of ? .orange : .primary) }
                }
                Section {
                    if problem != nil { Button("Try Saving Again") { keep() } }
                    if let weak = r.weak {
                        Button("Practice \(r.rooms.first { $0.id == weak }?.name ?? "This Room")") { again(level: game.deal.level, room: weak) }
                    }
                    Button(practice ? "Practice Again" : r.next.map { "Play Level \($0)" } ?? "Play Again") {
                        again(level: r.next ?? game.deal.level, room: game.deal.practice)
                    }
                    .bold()
                }
                // A run that isn't kept yet mustn't be replaced by the next one.
                .disabled(!practice && saved == nil && problem == nil)
            }
            .listStyle(.plain)
        }
    }

    private func again(level: Int, room: String?) {
        guard let deal = PalaceGame.deal(copy: copy, level: level, room: room) else { problem = "The game couldn't start. Close it and try again."; return }
        game.restart(deal)
        saved = nil; problem = nil; floor = nil; self.room = nil
    }

    /// The run is kept on this iPhone first; a level it unlocks changes the palace, so that needs a connection.
    private func keep() {
        guard let run = game.run else { return }
        let next = game.result?.next, palace = game.deal.palace
        problem = nil
        Task {
            do {
                saved = try await copy.save(run) ?? "Run saved"
            } catch {
                problem = "This run isn't saved. " + error.localizedDescription
                return
            }
            guard let next else { return }
            do {
                try await copy.save(.palaceLevel(next, unlock: true, in: palace))
                saved = "Run saved. Level \(next) unlocked."
            } catch {
                saved = (saved ?? "") + " Set Level \(next) yourself when you're back online."
            }
        }
    }
}

/// The floor with the spots in play. A tap goes to the nearest spot, so small rooms still work with a finger.
private struct GameMap: View {
    @Bindable var game: PalaceGame
    let map: PalaceMap
    let room: String?

    var body: some View {
        GeometryReader { geo in
            let cards = game.deal.cards.filter { $0.floor == map.id }
            let playing = Set(cards.map(\.room))
            let rects = Dictionary(map.rooms.map { ($0.id, $0.rect) }, uniquingKeysWith: { $1 })
            let fit = MapFit(map.rooms.filter { room == nil ? playing.contains($0.id) : $0.id == room }.map(\.rect), in: geo.size, padding: 20)
            let points = cards.compactMap { c in rects[c.room].map { r -> (PalaceDeal.Card, CGPoint) in
                let p = r.point(c.spot)
                return (c, .init(x: fit.origin.x + p.x * fit.scale, y: fit.origin.y + p.y * fit.scale))
            } }
            ZStack(alignment: .topLeading) {
                ForEach(map.rooms) { r in
                    let f = fit.frame(r.rect), here = game.phase == .learn && game.card.room == r.id
                    RoundedRectangle(cornerRadius: 4)
                        .fill(RoomColor.of(r.type).opacity(here ? 0.4 : playing.contains(r.id) ? 0.2 : 0.06))
                        .background(Color(.systemBackground), in: .rect(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(RoomColor.of(r.type), lineWidth: here ? 3 : 1))
                        .overlay(alignment: .topLeading) { Text(r.name).font(.caption2).lineLimit(1).padding(3) }
                        .frame(width: max(1, f.width), height: max(1, f.height))
                        .position(x: f.midX, y: f.midY)
                }
                ForEach(points, id: \.0.key) { c, at in spot(c, scale: fit.scale, rect: rects[c.room]).position(at) }
            }
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { tap in
                if let key = nearest(points, tap.location) { game.tapSpot(key) }
            })
            .dropDestination(for: String.self) { cards, at in
                guard let card = cards.first, let key = nearest(points, at) else { return false }
                game.place(card, at: key)
                return true
            }
        }
        .frame(minHeight: 180)
        .background(Color(.secondarySystemBackground))
        .clipShape(.rect(cornerRadius: 12))
    }

    private func nearest(_ points: [(PalaceDeal.Card, CGPoint)], _ at: CGPoint) -> String? {
        let hit = points.map { ($0.0.key, hypot($0.1.x - at.x, $0.1.y - at.y)) }.min { $0.1 < $1.1 }
        return hit.flatMap { $0.1 <= 36 ? $0.0 : nil }
    }

    private func spot(_ c: PalaceDeal.Card, scale: CGFloat, rect: PalaceRect?) -> some View {
        let box = rect?.box ?? .zero, gap = max(0.35, min(box.width, box.height) * 0.22) * scale
        let size = min(44, max(12, gap * 0.95))
        let card = game.phase == .learn ? nil : game.placed[c.key].flatMap { id in game.deal.cards.first { $0.card == id } }
        let now = game.phase == .learn && game.card.key == c.key
        return Circle()
            .fill(now ? Color.accentColor : card == nil ? Color(.systemBackground) : Color.yellow.opacity(0.5))
            .stroke(now ? Color.accentColor : .secondary, lineWidth: 1.5)
            .frame(width: size, height: size)
            .overlay { if let card { Text(card.short).font(.system(size: max(9, size * 0.42), weight: .bold)).foregroundStyle(card.red ? .red : .primary).fixedSize() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(c.room_name), \(c.spot)" + (card.map { ", \($0.name)" } ?? ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { game.tapSpot(c.key) }
    }
}
