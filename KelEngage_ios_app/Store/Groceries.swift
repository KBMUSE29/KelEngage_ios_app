import SwiftUI

// The grocery list (Kel, 2026-12-26): everything the planned meals need, added up by food, plus what Kel types. It works on
// its own; with Kroger connected, chosen products can go in Kel's Kroger cart (Kroger.swift).

/// What `KEPhone.groceries` returns.
struct GroceryList: Decodable {
    struct Item: Decodable, Identifiable, Equatable { let id: String, name: String, key: String, amount: String, buy: Buy?, meals: String, checked: Bool, in_cart: Bool, priority: String }
    /// How much, in `oz`, `fl oz`, `pack` or `each`.
    struct Buy: Decodable, Equatable { let n: Double, u: String }
    let items: [Item]
}
/// What `KEPhone.toShop` returns.
struct ToShop: Decodable {
    struct Item: Decodable, Identifiable { let id: String, name: String, amount: String, meals: String, basic: Bool, on_list: Bool }
    let meals: [String], items: [Item]
}

extension StoreCopy.Save {
    static func groceryAdd(_ text: String) -> Self {
        .change(.init(kind: "grocery_add", id: StoreCopy.newID("gr"), data: .object(["text": .string(text)]), canWait: true, label: "Grocery: \(text)"))
    }
    static func groceryCheck(_ id: String, _ done: Bool) -> Self { .change(.init(kind: "grocery_check", id: id, data: .object(["done": .bool(done)]))) }
    static func groceryRemove(_ id: String) -> Self { .change(.init(kind: "grocery_remove", id: id)) }
    static let groceryClear: Self = .change(.init(kind: "grocery_clear"))
    static func groceryCart(_ ids: [String]) -> Self { .change(.init(kind: "grocery_cart", data: .object(["ids": .array(ids.map(JSONValue.string))]))) }
    static func groceriesFromPlan(meals: [String], items: [String], id: String) -> Self {
        .change(.init(kind: "grocery_from_plan", id: id, data: .object(["meals": .array(meals.map(JSONValue.string)), "items": .array(items.map(JSONValue.string))])))
    }
}

struct GroceriesView: View {
    /// Straight on to Kroger's products, after the week's ingredients were reviewed.
    var goesToKroger = false
    @State private var model = DerivedModel<GroceryList>("groceries")
    var body: some View { StoreGate(model: model) { GroceriesPage(list: $0, goesToKroger: goesToKroger) }.navigationTitle("Grocery List").appPage() }
}

private struct GroceriesPage: View {
    @Environment(\.storeSave) private var save
    let list: GroceryList, goesToKroger: Bool
    @State private var text = ""
    @State private var clearing = false
    @State private var dragged = DraggedOrder()
    @FocusState private var isTyping: Bool
    #if os(iOS)
    @State private var kroger = KrogerState()
    #endif

    var body: some View {
        let left = dragged.sorted(list.items.filter { !$0.checked }), got = list.items.filter(\.checked)
        List {
            if save != nil {
                Section {
                    HStack {
                        TextField("Add something, like 2 lb apples", text: $text).focused($isTyping).submitLabel(.next).onSubmit(add)
                        Button("Add", systemImage: "plus.circle.fill", action: add).labelStyle(.iconOnly).buttonStyle(.borderless).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Section {
                if left.isEmpty { Text(got.isEmpty ? "Nothing on the list. Add things here, or from your Meal Plan." : "You've got everything.").foregroundStyle(.secondary) }
                ForEach(left) { row($0) }.draggable(left.map(\.id), move: save?.isBusy == false ? { move($0) } : nil)
            } header: { if !left.isEmpty { Text("\(left.count) to Get") } } footer: { if left.count > 1, save != nil { Text("Touch and hold an item to move it or set its priority.") } }
            if !got.isEmpty {
                Section {
                    ForEach(got) { row($0) }
                    if save != nil { Button("Clear These") { clearing = true } }
                } header: { Text("Got") }
            }
            #if os(iOS)
            KrogerSection(kroger: kroger, count: left.count)
            #endif
        }
        .toolbar {
            if !left.isEmpty { ToolbarItem(placement: .primaryAction) { ShareLink(item: left.map { [$0.amount, $0.name].filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: "\n")) } }
        }
        #if os(iOS)
        .modifier(KrogerPages(kroger: kroger, items: left, opens: goesToKroger))
        #endif
        .confirmationDialog("Clear what you've got?", isPresented: $clearing, titleVisibility: .visible) { Button("Clear \(got.count)", role: .destructive) { save?.run(.groceryClear) } }
    }

    private func move(_ move: ListMove) {
        guard let save else { return }
        let items = Dictionary(list.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), was = list.items.filter { !$0.checked }.map(\.id)
        let old = Priority(saved: items[move.id]?.priority), priority = move.priority { Priority(saved: items[$0]?.priority) }
        dragged.save(move.shown, .groceriesMoved(move.shown, was: was, item: move.id, priority: priority), undo: .groceriesMoved(was, was: move.shown, item: move.id, priority: old), with: save)
    }

    private func row(_ item: GroceryList.Item) -> some View {
        Button { save?.run(.groceryCheck(item.id, !item.checked)) } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: item.checked ? "checkmark.circle.fill" : "circle").foregroundStyle(item.checked ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if !item.checked { PriorityMark(priority: Priority(saved: item.priority)) }
                        Text(item.name.prefix(1).uppercased() + item.name.dropFirst()).strikethrough(item.checked).foregroundStyle(item.checked ? .secondary : .primary)
                        Spacer()
                        Text(item.amount).foregroundStyle(.secondary)
                    }
                    let detail = item.checked && item.in_cart ? "In your Kroger cart" : item.meals
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(save == nil)
        .accessibilityValue(item.checked ? "Got it" : "To get")
        .contextMenu {
            let priority = Priority(saved: item.priority)
            if let save, !item.checked { PriorityMenu(priority: priority) { save.run(.groceryPriority(item.id, $0), undo: .groceryPriority(item.id, priority)) } }
        }
        .swipeActions { if let save { Button("Remove", role: .destructive) { save.run(.groceryRemove(item.id)) } } }
    }

    private func add() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        save?.run(.groceryAdd(String(typed.prefix(200))))
        text = ""
        isTyping = true
    }
}

/// What the planned meals need: untick what's already in the kitchen, then on to the list and Kroger.
struct AddToGroceriesSheet: View {
    let added: () -> Void
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var need: ToShop?
    @State private var picked: Set<String> = []
    @State private var problem: String?
    @State private var id = StoreCopy.newID("gr")

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                Section {
                    ForEach(need?.items ?? []) { item in
                        PickRow(title: [item.amount, item.name].filter { !$0.isEmpty }.joined(separator: " "), detail: item.meals + (item.on_list ? " · adds to what's on the list" : ""), isOn: picked.contains(item.id)) {
                            if picked.remove(item.id) == nil { picked.insert(item.id) }
                        }
                    }
                } header: { Text("\(picked.count) to Buy") } footer: { Text("Untick what you already have at home. Amounts are for the servings you're making. Next puts the rest on your grocery list, then finds it at Kroger. Nothing goes in your cart until you say so.") }
            }
            .navigationTitle("Review Groceries").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SaveFormButton(title: "Next", problem: $problem) { .groceriesFromPlan(meals: need?.meals ?? [], items: Array(picked), id: id) } done: { _ in added(); dismiss() }.disabled(need == nil) }
            }
        }
        .onAppear {
            guard need == nil else { return }
            do {
                let found = try Rules.shared.derive("toShop", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), as: ToShop.self)
                need = found
                picked = Set(found.items.filter { !$0.basic }.map(\.id))
            } catch { problem = error.localizedDescription }
        }
    }
}
