import SwiftUI

/// What `KEPhone.palace` returns (derive-body.js).
struct PalaceData: Decodable {
    struct Run: Decodable { let date: String, level: Int, right: Int, cards: Int, time: String? }
    struct Room: Decodable, Identifiable { let id: String, name: String, type: String, first: Int, last: Int }
    struct Floor: Decodable, Identifiable { let id: String, name: String, rooms: [Room] }
    struct Card: Decodable, Identifiable { let id: String, short: String, name: String, character: String }
    let has: Bool
    var name: String? = nil
    var level: Int? = nil, max_level: Int? = nil, cards: Int? = nil, best: Int? = nil, perfect: Int? = nil
    var best_time: String? = nil
    var last: Run? = nil
    var floors: [Floor]? = nil
    var spots: [String]? = nil
    var deck: [Card]? = nil
}

/// Card Palace on the phone: where you stand, the route to walk in your head, and each card's character, to study
/// away from the web app (building the palace and playing a run stay in Kel Engage).
struct PalaceView: View {
    @State private var model = DerivedModel<PalaceData>("palace")

    var body: some View {
        StoreGate(model: model) { p in
            if p.has {
                List {
                    Section {
                        LabeledContent("Level", value: "\(p.level ?? 1) of \(p.max_level ?? 1)")
                        LabeledContent("Cards a run", value: "\(p.cards ?? 0)")
                        LabeledContent("Best at this level", value: "\(p.best ?? 0) of \(p.cards ?? 0)")
                        if let perfect = p.perfect, perfect > 0 { LabeledContent("Perfect runs", value: "\(perfect)") }
                        if let t = p.best_time { LabeledContent("Fastest perfect run", value: t) }
                        if let r = p.last {
                            LabeledContent("Last run", value: "\(DayText.short(r.date) ?? r.date) · \(r.right) of \(r.cards)\(r.time.map { " · \($0)" } ?? "")")
                        }
                    } header: {
                        Text(p.name ?? "My palace")
                    }
                    Section {
                        NavigationLink("The Route") { PalaceRouteView(floors: p.floors ?? [], spots: p.spots ?? []) }
                        NavigationLink("Card Characters") { PalaceCardsView(deck: p.deck ?? []) }
                    } footer: {
                        Text("Build your palace and play a run in Kel Engage.")
                    }
                    StoreFooter(saves: false)
                }
            } else {
                ContentUnavailableView("No Palace Yet", systemImage: "building.columns", description: Text("Set up your Card Palace in Kel Engage, under Mind."))
            }
        }
        .navigationTitle("Card Palace")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The floors and their rooms in route order, with the spot numbers each room holds.
struct PalaceRouteView: View {
    let floors: [PalaceData.Floor]
    let spots: [String]

    var body: some View {
        List {
            Section {
                Text("In each room: \(spots.joined(separator: ", ")).").foregroundStyle(.secondary)
            }
            ForEach(floors) { floor in
                Section(floor.name.isEmpty ? "Floor" : floor.name) {
                    if floor.rooms.isEmpty { Text("No rooms on this floor").foregroundStyle(.secondary) }
                    ForEach(floor.rooms) { room in
                        LabeledContent {
                            Text("\(room.first)–\(room.last)").monospacedDigit()
                        } label: {
                            Text(room.name.isEmpty ? room.type : room.name)
                            if !room.name.isEmpty && room.type != "Room" { Text(room.type) }
                        }
                    }
                }
            }
        }
        .navigationTitle("The Route")
    }
}

/// Every card's character. Quiz hides them until you tap a card, to test yourself.
struct PalaceCardsView: View {
    let deck: [PalaceData.Card]
    @State private var quiz = false
    @State private var shown: Set<String> = []

    var body: some View {
        List {
            Section {
                Toggle("Quiz Me", isOn: $quiz).onChange(of: quiz) { shown = [] }
            } footer: {
                if quiz { Text("Think of the character, then tap the card to check.") }
            }
            ForEach(["S", "H", "D", "C"], id: \.self) { suit in
                Section(Self.suitName[suit] ?? suit) {
                    ForEach(deck.filter { $0.id.hasSuffix(suit) }) { card in
                        let visible = !quiz || shown.contains(card.id)
                        Button {
                            if quiz { shown.formSymmetricDifference([card.id]) }
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(card.short).font(.headline.monospacedDigit()).frame(minWidth: 44, alignment: .leading)
                                    .foregroundStyle(suit == "H" || suit == "D" ? .red : .primary)
                                Text(visible ? card.character : "Tap to see").foregroundStyle(visible ? .primary : .secondary)
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(visible ? "\(card.name): \(card.character)" : "\(card.name), hidden")
                    }
                }
            }
        }
        .navigationTitle("Card Characters")
    }

    private static let suitName = ["S": "Spades ♠", "H": "Hearts ♥", "D": "Diamonds ♦", "C": "Clubs ♣"]
}
