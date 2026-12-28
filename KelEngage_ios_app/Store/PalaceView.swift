import SwiftUI

/// What `KEPhone.palace` (short, for Mind) and `KEPhone.palaceBuild` return.
struct PalaceData: Decodable {
    struct Run: Decodable { let date: String, level: Int, right: Int, cards: Int, time: String? }
    struct Room: Decodable, Identifiable { let id: String, name: String, type: String, first: Int, last: Int }
    struct Floor: Decodable, Identifiable { let id: String, name: String, rooms: [Room] }
    struct Card: Decodable, Identifiable { let id: String, short: String, name: String, character: String }
    struct Listed: Decodable, Identifiable { let id: String, name: String, rooms: Int, floors: Int, primary: Bool }
    struct Stop: Decodable, Identifiable { let id: String, form: RoomForm }
    struct Words: Decodable, Identifiable { let id: String, text: String }
    let has: Bool
    var name: String? = nil
    var level: Int? = nil, max_level: Int? = nil, cards: Int? = nil, best: Int? = nil, perfect: Int? = nil
    var best_time: String? = nil
    var last: Run? = nil
    var floors: [Floor]? = nil
    var spots: [String]? = nil
    var deck: [Card]? = nil
    // For building it.
    var id: String? = nil, types: [String]? = nil, max_floors: Int? = nil, palaces: [Listed]? = nil
    var timed: Bool? = nil, level_rooms: Int? = nil, spots_each: Int? = nil, start: String? = nil
    var route: [Stop]? = nil, maps: [PalaceMap]? = nil, ranks: [Words]? = nil, suits: [Words]? = nil
}

/// A floor's map: its rooms bottom to top.
struct PalaceMap: Decodable, Identifiable {
    struct Room: Decodable, Identifiable { let id: String, name: String, type: String, n: Int, rect: PalaceRect }
    let id: String, name: String, rooms: [Room]
    var was: [String: PalaceRect]? = nil
}

/// Card Palace: play a run, build the palace (floors, rooms, maps) and edit each card's character, by Engage web's rules.
struct PalaceView: View {
    @State private var model = DerivedModel<PalaceData>("palaceBuild")

    var body: some View {
        StoreGate(model: model) { p in
            if p.has, let id = p.id { PalaceHome(p: p, id: id).id(id) } else { PalaceSetup() }
        }
        .navigationTitle("Card Palace")
        .appPage()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A page pushed from Card Palace. It isn't drawn again when this one changes and doesn't get its environment, so it
/// follows the store and saves on its own.
private struct PalacePage<Page: View>: View {
    @State private var model = DerivedModel<PalaceData>("palaceBuild")
    @ViewBuilder let page: (PalaceData, String) -> Page

    var body: some View {
        StoreGate(model: model) { p in
            if let id = p.id {
                page(p, id)
            } else {
                ContentUnavailableView("No Palace", systemImage: "building.columns", description: Text("Go back to set one up."))
            }
        }
    }
}

/// First time: the floors.
private struct PalaceSetup: View {
    @Environment(\.storeSave) private var save
    @State private var count = 1
    @State private var names = Array(repeating: "", count: 6)
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Text("A memory palace for a deck of cards: the rooms of a place you know well, walked in order, five spots in each room, one card per spot.")
            }
            Section("Your Floors") {
                Stepper("\(count) \(count == 1 ? "floor" : "floors")", value: $count, in: 1...6)
                ForEach(0..<count, id: \.self) { i in TextField(i == 0 ? "Main floor" : i == 1 ? "Upstairs" : "Floor \(i + 1)", text: $names[i]) }
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            if save != nil {
                Section { SaveFormButton(title: "Next: Add Rooms", problem: $problem) { .palaceSetup(Array(names.prefix(count))) } done: { _ in } }
            }
        }
        .keyboardDoneButton()
    }
}

private struct PalaceHome: View {
    @Environment(\.storeSave) private var save
    @Environment(StoreCopy.self) private var copy
    let p: PalaceData
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var game: PalaceGame?
    @State private var problem: String?
    /// The floor whose map and rooms show, each floor's unsaved map changes, and the room selected on the map.
    @State private var floorID: String?
    @State private var drafts: [String: PalaceMapDraft] = [:]
    @State private var selected: String?
    @State private var editing: PalaceData.Stop?
    @State private var adding: PalaceData.Floor?
    @State private var leaving = false

    private var unsaved: Bool { drafts.values.contains(where: \.isChanged) }

    var body: some View {
        let rooms = p.route ?? [], level = p.level ?? 1, floors = p.floors ?? []
        let floor = floors.first { $0.id == floorID } ?? floors.first
        List {
            if rooms.isEmpty {
                Section { Text("Add the rooms in the order you walk through them. Each one holds five cards.").foregroundStyle(.secondary) }
            } else {
                Section {
                    Stepper {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Level \(level)").font(.headline)
                            let each = p.spots_each ?? 5, n = p.level_rooms ?? 1
                            Text("\(n) \(n == 1 ? "room" : "rooms") · \(p.cards ?? 0) cards · \(each) \(each == 1 ? "spot" : "spots") each\(p.timed == true ? " · timed" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } onIncrement: {
                        if level < p.max_level ?? 1 { save?.run(.palaceLevel(level + 1, in: id)) }
                    } onDecrement: {
                        if level > 1 { save?.run(.palaceLevel(level - 1, in: id)) }
                    }
                    .disabled(save == nil || save?.isBusy == true)
                    if rooms.count > 1 {
                        Picker("Start at", selection: Binding(get: { p.start ?? rooms[0].id }, set: { save?.run(.palaceStart($0, in: id)) })) {
                            ForEach(Array(rooms.enumerated()), id: \.element.id) { i, room in Text("\(i + 1). \(room.form.name)").tag(room.id) }
                        }
                        .disabled(save == nil || save?.isBusy == true)
                    }
                    Button("Learn \(p.cards ?? 0) Cards", systemImage: "play.fill") { play() }.bold()
                    if let problem { Text(problem).foregroundStyle(.red) }
                } header: {
                    Text("Play")
                } footer: {
                    Text(stats)
                }
            }
            if let floor {
                mapSection(floor, floors)
                roomsSection(floor)
            }
            Section("More") {
                NavigationLink { PalacePage { PalaceFloorsView(p: $0, id: $1) } } label: { LabeledContent("Floors", value: "\((p.floors ?? []).count)") }
                NavigationLink("Card Characters") { PalacePage { PalaceCardsView(p: $0, id: $1) } }
                NavigationLink { PalacePage { p, _ in PalacesView(palaces: p.palaces ?? []) } } label: { LabeledContent("Palaces", value: p.name ?? "My palace") }
            }
            StoreFooter(saves: false)
        }
        .fullScreenCover(item: $game) { PalaceGameView(game: $0) }
        .sheet(item: $editing) { RoomSheet(stop: $0, p: p, id: id) }
        .sheet(item: $adding) { AddRoomSheet(floor: $0, types: p.types ?? ["Room"], palace: id) }
        .navigationBarBackButtonHidden(unsaved)
        .toolbar { if unsaved { ToolbarItem(placement: .cancellationAction) { Button("Back", systemImage: "chevron.backward") { leaving = true } } } }
        .confirmationDialog("Discard your map changes?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
        } message: {
            Text("To keep them, tap Save Floor on each floor you changed.")
        }
    }

    /// One map, with a tab per floor, as on the web.
    private func mapSection(_ floor: PalaceData.Floor, _ floors: [PalaceData.Floor]) -> some View {
        Section("Map") {
            if floors.count > 1 {
                Picker("Floor", selection: Binding(get: { floor.id }, set: { floorID = $0; selected = nil })) {
                    ForEach(floors) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }
            if let map = p.maps?.first(where: { $0.id == floor.id }), !map.rooms.isEmpty {
                PalaceMapCard(map: map, palace: id, draft: $drafts[floor.id], selected: $selected).id(floor.id)
            } else {
                Text("No rooms on \(floor.name) yet. Add one below.").foregroundStyle(.secondary)
            }
        }
    }

    /// The shown floor's rooms in route order: add, edit, find on the map, and drag to reorder.
    private func roomsSection(_ floor: PalaceData.Floor) -> some View {
        let rooms = floor.rooms
        return Section {
            ForEach(rooms) { room in
                HStack {
                    Button { editing = p.route?.first { $0.id == room.id } } label: {
                        LabeledContent {
                            Text("\(room.first)–\(room.last)").monospacedDigit()
                        } label: {
                            Text(room.name).foregroundStyle(.primary)
                            if room.type != "Room" { Text(room.type) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(save == nil)
                    Button("Show \(room.name) on the Map", systemImage: selected == room.id ? "mappin.circle.fill" : "mappin.circle") {
                        selected = selected == room.id ? nil : room.id
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
                }
            }
            .onMove { from, to in
                guard let i = from.first, let target = rooms[safe: to > i ? to - 1 : to], target.id != rooms[i].id else { return }
                save?.run(.roomMove(rooms[i].id, to: target.id, in: id))
            }
            .moveDisabled(save == nil || save?.isBusy == true)
            if save != nil { Button("Add Room", systemImage: "plus") { adding = floor } }
        } header: {
            Text("Route · \(floor.name)")
        } footer: {
            Text("Walk the rooms in this order. In each room, look \((p.spots ?? []).joined(separator: ", ")). Tap a room to edit it, or hold and drag it to move it.")
        }
    }

    private var stats: String {
        var lines: [String] = []
        if let best = p.best, best > 0 { lines.append("Best at this level: \(best) of \(p.cards ?? 0)") }
        if let n = p.perfect, n > 0 { lines.append("\(n) perfect \(n == 1 ? "run" : "runs")" + (p.best_time.map { ", fastest \($0)" } ?? "")) }
        if let r = p.last { lines.append("Last played \(DayText.short(r.date) ?? r.date): \(r.right) of \(r.cards)") }
        return lines.joined(separator: "\n")
    }

    private func play() {
        game = PalaceGame.start(copy: copy)
        problem = game == nil ? "The game couldn't start. Try again." : nil
    }
}

private struct AddRoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    let floor: PalaceData.Floor
    let types: [String]
    let palace: String
    @State private var room = StoreCopy.newID("r")
    @State private var name = ""
    @State private var type = "Room"
    @State private var added: [String] = []
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (Kitchen)", text: $name).focused($focused)
                    Picker("Type", selection: $type) { ForEach(types, id: \.self) { Text($0) } }
                    SaveFormButton(title: "Add Room", problem: $problem) { .roomAdd(room, name: name, floor: floor.id, type: type, in: palace) } done: { _ in
                        added.append(name)
                        name = ""; type = "Room"; room = StoreCopy.newID("r"); focused = true
                    }
                } footer: {
                    if !added.isEmpty { Text("Added: " + added.joined(separator: ", ")) }
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle(floor.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct RoomSheet: View {
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let stop: PalaceData.Stop
    let p: PalaceData
    let id: String
    @State private var form: RoomForm
    @State private var problem: String?
    @State private var removing = false

    init(stop: PalaceData.Stop, p: PalaceData, id: String) {
        self.stop = stop
        self.p = p
        self.id = id
        _form = State(initialValue: stop.form)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $form.name)
                Picker("Floor", selection: $form.floor) { ForEach(p.floors ?? []) { Text($0.name).tag($0.id) } }
                Picker("Type", selection: $form.type) { ForEach(p.types ?? [form.type], id: \.self) { Text($0) } }
                Section {
                    ForEach(p.spots ?? [], id: \.self) { spot in
                        LabeledContent(spot.capitalized) {
                            TextField("The fireplace", text: Binding(get: { form.spots[spot] ?? "" }, set: { form.spots[spot] = $0 })).multilineTextAlignment(.trailing)
                        }
                    }
                } header: {
                    Text("What's at Each Spot")
                } footer: {
                    Text("Optional. The story uses them.")
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                Section { Button("Remove Room", role: .destructive) { removing = true } }
            }
            .confirmationDialog("Remove \(stop.form.name)?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { save?.run(.roomRemove(stop.id, in: id)); dismiss() }
            } message: {
                Text("Its place on the map and what's at its spots go too.")
            }
            .navigationTitle("Room")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .roomEdit(stop.id, form, was: stop.form, in: id) } done: { _ in dismiss() }
                }
            }
        }
    }
}

private struct PalaceFloorsView: View {
    @Environment(\.storeSave) private var save
    let p: PalaceData
    let id: String
    @State private var renaming: PalaceData.Floor?
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        let floors = p.floors ?? []
        List {
            Section {
                ForEach(Array(floors.enumerated()), id: \.element.id) { i, floor in
                    HStack {
                        Button { name = floor.name; renaming = floor } label: { Text(floor.name).foregroundStyle(.primary) }
                        Spacer()
                        Button("Move \(floor.name) Up", systemImage: "arrow.up") { save?.run(.floorMove(floor.id, up: true, in: id)) }.disabled(i == 0)
                        Button("Move \(floor.name) Down", systemImage: "arrow.down") { save?.run(.floorMove(floor.id, up: false, in: id)) }.disabled(i == floors.count - 1)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                if floors.count < p.max_floors ?? 6 { Button("Add Floor", systemImage: "plus") { name = ""; adding = true } }
            } footer: {
                Text("Tap a floor to rename it. A floor's rooms move with it on the route.")
            }
            .disabled(save == nil || save?.isBusy == true)
        }
        .navigationTitle("Floors")
        .appPage()
        .alert("Rename Floor", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { floor in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save?.run(.floorRename(floor.id, name, was: floor.name, in: id)) }
        }
        .alert("New Floor", isPresented: $adding) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") { save?.run(.floorAdd(name, in: id)) }
        }
    }
}

/// More than one palace: which is primary, rename, add, delete.
private struct PalacesView: View {
    @Environment(\.storeSave) private var save
    let palaces: [PalaceData.Listed]
    @State private var renaming: PalaceData.Listed?
    @State private var deleting: PalaceData.Listed?
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        List {
            Section {
                ForEach(palaces) { p in
                    Menu {
                        if !p.primary { Button("Make Primary", systemImage: "star") { save?.run(.palacePrimary(p.id)) } }
                        Button("Rename", systemImage: "pencil") { name = p.name; renaming = p }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).foregroundStyle(.primary)
                                Text("\(p.rooms) \(p.rooms == 1 ? "room" : "rooms") · \(p.floors) \(p.floors == 1 ? "floor" : "floors")").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if p.primary { Text("Primary").font(.caption).foregroundStyle(.secondary) }
                            Image(systemName: "ellipsis")
                        }
                    }
                }
                Button("New Palace", systemImage: "plus") { name = ""; adding = true }
            } footer: {
                Text("The primary palace is the one you play and edit. A new one starts with one floor and becomes the primary.")
            }
            .disabled(save == nil || save?.isBusy == true)
        }
        .navigationTitle("Palaces")
        .appPage()
        .alert("Rename Palace", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save?.run(.palaceRename(p.id, name)) }
        }
        .alert("New Palace", isPresented: $adding) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") { save?.run(.palaceAdd(name)) }
        }
        .alert("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { p in
            Button("Keep It", role: .cancel) {}
            Button("Delete", role: .destructive) { save?.run(.palaceDelete(p.id)) }
        } message: { _ in
            Text("Its floors, rooms, characters and scores leave the app.")
        }
    }
}

/// Every card's character, and the figure per value and material per suit that suggest them. Quiz hides them until tapped.
struct PalaceCardsView: View {
    let p: PalaceData
    let id: String
    @Environment(\.storeSave) private var save
    @State private var quiz = false
    @State private var shown: Set<String> = []
    @State private var query = ""
    @State private var editing: Word?
    @State private var text = ""

    private struct Word { let of: String, id: String, name: String, was: String }

    var body: some View {
        let deck = p.deck ?? [], q = query.trimmingCharacters(in: .whitespaces)
        List {
            if q.isEmpty {
                Section {
                    Toggle("Quiz Me", isOn: $quiz).onChange(of: quiz) { shown = [] }
                } footer: {
                    Text(quiz ? "Think of the character, then tap the card to check." : "Tap one to change it. Clear it to get the suggestion back.")
                }
                if !quiz {
                    Section {
                        DisclosureGroup("Values and Suits") {
                            ForEach(p.ranks ?? []) { w in row(w.id, w.text, red: false) { edit(.init(of: "rank", id: w.id, name: "Figure for \(w.id)", was: w.text)) } }
                            ForEach(p.suits ?? []) { w in
                                row(Self.symbol[w.id] ?? w.id, w.text, red: w.id == "H" || w.id == "D") { edit(.init(of: "suit", id: w.id, name: Self.suitName[w.id] ?? w.id, was: w.text)) }
                            }
                        }
                    } footer: {
                        Text("One figure per value and one material per suit make each card's suggestion.")
                    }
                }
            }
            ForEach(["S", "H", "D", "C"], id: \.self) { suit in
                let cards = deck.filter { $0.id.hasSuffix(suit) && (q.isEmpty || "\($0.name) \($0.short) \($0.character)".localizedCaseInsensitiveContains(q)) }
                if !cards.isEmpty {
                    Section(Self.suitName[suit] ?? suit) {
                        ForEach(cards) { card in
                            let visible = !quiz || shown.contains(card.id)
                            row(card.short, visible ? card.character : "Tap to see", red: suit == "H" || suit == "D", dim: !visible) {
                                if quiz { shown.formSymmetricDifference([card.id]) } else { edit(.init(of: "card", id: card.id, name: card.name, was: card.character)) }
                            }
                            .accessibilityLabel(visible ? "\(card.name): \(card.character)" : "\(card.name), hidden")
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search cards")
        .navigationTitle("Card Characters")
        .appPage()
        .alert(editing?.name ?? "", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { w in
            TextField("Suggestion", text: $text)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save?.run(.palaceWords(w.of, w.id, text, was: w.was, in: id)) }
        }
    }

    private func edit(_ word: Word) {
        guard save != nil, save?.isBusy != true else { return }
        text = word.was
        editing = word
    }

    private func row(_ label: String, _ text: String, red: Bool, dim: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.headline.monospacedDigit()).frame(minWidth: 44, alignment: .leading).foregroundStyle(red ? .red : .primary)
                Text(text).foregroundStyle(dim ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private static let symbol = ["S": "♠", "H": "♥", "D": "♦", "C": "♣"]
    private static let suitName = ["S": "Spades ♠", "H": "Hearts ♥", "D": "Diamonds ♦", "C": "Clubs ♣"]
}
