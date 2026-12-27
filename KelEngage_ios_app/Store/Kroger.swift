#if os(iOS)
import SwiftUI

// Kroger (Kel, 2026-12-26): finds the grocery list at Kel's store and puts the products Kel picks in Kel's Kroger cart, through
// the Companion (KelEngage companion/src/kroger.ts), which holds the keys. Nothing is bought here: Kroger only lets an app add
// to the cart, and paying happens at Kroger.

struct KrogerStore: Codable, Equatable, Identifiable { let id: String, name: String, chain: String, address: String }
struct KrogerProduct: Codable, Equatable, Identifiable {
    let upc: String, name: String, brand: String, size: String, price: Double?, promo: Double?, image: String?, aisle: String?, stock: String?
    var id: String { upc }
    var cost: Double? { promo ?? price }
    var isOut: Bool { stock == "TEMPORARILY_OUT_OF_STOCK" }
}
struct KrogerCartItem: Codable, Equatable { let upc: String, quantity: Int }

struct KrogerError: LocalizedError, Equatable {
    enum Kind { case notSetUp, notConnected, unsure, other }
    let kind: Kind, message: String
    var errorDescription: String? { message }

    static func from(status: Int, body: String) -> KrogerError? {
        if (200..<300).contains(status) { return nil }
        switch (status, (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["error"] ?? "") {
        case (404, _), (503, _): return .init(kind: .notSetUp, message: "Kroger isn't set up on the Companion yet.")
        case (409, "kroger not connected"): return .init(kind: .notConnected, message: "Connect your Kroger account first.")
        case (_, "cart unsure"): return .init(kind: .unsure, message: "Kroger didn't answer clearly, so these may already be in your cart. Look there before adding them again.")
        case (502, "kroger key refused"): return .init(kind: .other, message: "Kroger refused the Companion's key. It needs to be checked.")
        case (502, "kroger cart not allowed"): return .init(kind: .other, message: "Kroger doesn't let this key add to a cart. Turn on the Cart API for it at developer.kroger.com.")
        case (502, "kroger refused the items"): return .init(kind: .other, message: "Kroger refused those products. Nothing was added. Try choosing different ones.")
        case (429, _): return .init(kind: .other, message: "That's all Kroger allows for now. Try again later.")
        case (401, _), (403, _): return .init(kind: .other, message: "This iPhone may not use Kroger. Pair it with Full data in Settings.")
        default: return .init(kind: .other, message: "Kroger can't be reached right now. Nothing was added.")
        }
    }
}

extension CompanionAPI {
    struct KrogerStatus: Decodable { let set_up: Bool, connected: Bool }

    private func kroger<T: Decodable>(_ path: String, method: String = "GET", query: [String: String] = [:], json: [String: Any]? = nil, as type: T.Type) async throws -> T {
        do {
            let data = try await send("api/kroger/\(path)", method: method, query: query.map { URLQueryItem(name: $0.key, value: $0.value) }, json: json, timeout: 40) { status, text in
                if let e = KrogerError.from(status: status, body: text) { throw e }
            }
            return try JSONDecoder().decode(type, from: data)
        } catch let e as KrogerError { throw e } catch {
            // No answer after the cart was sent: it may have been added.
            if path == "cart" { throw KrogerError.from(status: 502, body: #"{"error":"cart unsure"}"#)! }
            throw KrogerError(kind: .other, message: "Offline or the Companion can't be reached.")
        }
    }
    func krogerStatus() async throws -> KrogerStatus { try await kroger("status", as: KrogerStatus.self) }
    func krogerStores(zip: String) async throws -> [KrogerStore] {
        struct Reply: Decodable { let stores: [KrogerStore] }
        return try await kroger("stores", query: ["zip": zip], as: Reply.self).stores
    }
    func krogerProducts(_ term: String, store: String) async throws -> [KrogerProduct] {
        struct Reply: Decodable { let products: [KrogerProduct] }
        return try await kroger("products", query: ["term": KrogerChoices.term(term), "store": store], as: Reply.self).products
    }
    /// Kroger's own sign-in page; anything but Kroger's address is refused.
    func krogerConnect(chain: String) async throws -> URL {
        struct Reply: Decodable { let url: URL }
        let url = try await kroger("connect", method: "POST", json: ["chain": chain], as: Reply.self).url
        guard url.scheme == "https", url.host() == "api.kroger.com" else { throw KrogerError(kind: .other, message: "That wasn't Kroger's sign-in page.") }
        return url
    }
    func krogerDisconnect() async throws {
        struct Reply: Decodable { let connected: Bool }
        _ = try await kroger("connect", method: "DELETE", as: Reply.self)
    }
    func krogerAdd(_ items: [KrogerCartItem], pickup: Bool, cid: String) async throws -> Int {
        struct Reply: Decodable { let added: Int }
        return try await kroger("cart", method: "POST", json: ["cid": cid, "modality": pickup ? "PICKUP" : "DELIVERY", "items": items.map { ["upc": $0.upc, "quantity": $0.quantity] as [String: Any] }], as: Reply.self).added
    }
}

/// Kel's store and the product picked last for each food, kept on this iPhone.
enum KrogerChoices {
    static let storeKey = "krogerStore", picksKey = "krogerPicks"
    static func store(_ defaults: UserDefaults = .standard) -> KrogerStore? { defaults.data(forKey: storeKey).flatMap { try? JSONDecoder().decode(KrogerStore.self, from: $0) } }
    /// The iPhone types curly apostrophes, which Kroger's search doesn't know.
    static func term(_ food: String) -> String { food.replacing("\u{2019}", with: "'").replacing("\u{2018}", with: "'") }
    static func remember(_ upc: String, for food: String, _ defaults: UserDefaults = .standard) {
        var picks = defaults.dictionary(forKey: picksKey) as? [String: String] ?? [:]
        picks[food] = upc
        defaults.set(picks, forKey: picksKey)
    }
    /// The one picked last time while it's still sold, or the first that's in stock.
    static func best(_ products: [KrogerProduct], for food: String, _ defaults: UserDefaults = .standard) -> KrogerProduct? {
        let last = (defaults.dictionary(forKey: picksKey) as? [String: String])?[food]
        return products.first { $0.upc == last && !$0.isOut } ?? products.first { !$0.isOut } ?? products.first
    }
    /// How many packages cover what's needed: "2 lb" of a "16 oz" is 2. One when the size doesn't say.
    static func count(_ buy: GroceryList.Buy?, size: String) -> Int {
        guard let buy else { return 1 }
        func up(_ n: Double) -> Int { min(20, max(1, Int((n - 0.05).rounded(.up)))) }
        if buy.u == "pack" { return up(buy.n) }
        guard let m = size.lowercased().firstMatch(of: /^\s*(\d+(?:\.\d+)?)\s*(fl oz|oz|lb|each|ea|ct)\b/), let n = Double(m.1), n > 0 else { return 1 }
        switch (buy.u, m.2) {
        case ("oz", "oz"), ("fl oz", "fl oz"), ("each", "each"), ("each", "ea"), ("each", "ct"): return up(buy.n / n)
        case ("oz", "lb"): return up(buy.n / (n * 16))
        default: return 1
        }
    }
    /// The store's own site for the cart.
    static func cart(_ store: KrogerStore?) -> URL {
        let sites = ["KINGSOOPERS": "kingsoopers", "CITYMARKET": "citymarket", "SMITHS": "smithsfoodanddrug", "FRYS": "frysfood", "FRED": "fredmeyer", "FREDMEYER": "fredmeyer", "RALPHS": "ralphs", "QFC": "qfc", "DILLONS": "dillons", "HARRISTEETER": "harristeeter", "MARIANOS": "marianos", "PICKNSAVE": "picknsave"]
        let key = (store?.chain ?? "").uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return URL(string: "https://www.\(sites[key] ?? "kroger").com/cart")!
    }
}

/// What the grocery list knows about Kroger. The list's own pages open from the whole screen, not from this section: one
/// opened from a list's section closes when the section is drawn again.
@Observable final class KrogerState {
    enum Place: String, Identifiable { case store, find; var id: String { rawValue } }
    var place: Place?
    var status: CompanionAPI.KrogerStatus?
    var problem: String?
    /// Products come next, once a store is chosen.
    private var isShopping = false

    func check(_ api: CompanionAPI?) async {
        guard let api else { problem = "Pair this iPhone in Settings to use Kroger."; return }
        do {
            status = try await api.krogerStatus()
            problem = nil
        } catch let e as KrogerError where e.kind == .notSetUp {
            status = .init(set_up: false, connected: false)
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    func shop() {
        isShopping = KrogerChoices.store() == nil
        place = isShopping ? .store : .find
    }
    func closed() {
        if isShopping, KrogerChoices.store() != nil { place = .find }
        isShopping = false
    }
}

/// On the grocery list: choose a store, connect, then find the products.
struct KrogerSection: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.openURL) private var openURL
    let kroger: KrogerState, count: Int
    @AppStorage(KrogerChoices.storeKey) private var storeData = Data()

    private var store: KrogerStore? { try? JSONDecoder().decode(KrogerStore.self, from: storeData) }

    var body: some View {
        Section {
            if let status = kroger.status, !status.set_up {
                Text("Kroger isn't set up on the Companion yet.").foregroundStyle(.secondary)
            } else if let status = kroger.status {
                if count > 0 {
                    Button("Put \(count == 1 ? "1 Item" : "\(count) Items") in My Kroger Cart", systemImage: "cart.badge.plus") { kroger.shop() }.bold()
                }
                Button { kroger.place = .store } label: {
                    LabeledContent { Text(store?.name ?? "Choose").lineLimit(1) } label: { Label("Store", systemImage: "storefront") }
                }
                .foregroundStyle(.primary)
                if let store {
                    if status.connected {
                        Button("Open My Cart", systemImage: "cart") { openURL(KrogerChoices.cart(store)) }
                    } else {
                        KrogerConnectButton(store: store) { kroger.problem = $0 }
                    }
                }
            } else if kroger.problem == nil { ProgressView() }
            if let problem = kroger.problem { Text(problem).foregroundStyle(.orange) }
        } header: { Text("Kroger") } footer: {
            if kroger.status?.set_up == true { Text("What's on this list isn't in your cart yet. You check the products and prices first, then pay at Kroger.") }
        }
    }
}

/// Opens Kroger's sign-in page in Safari.
private struct KrogerConnectButton: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.openURL) private var openURL
    let store: KrogerStore, failed: (String) -> Void
    var body: some View {
        Button("Connect My Kroger Account", systemImage: "person.badge.key") {
            guard let api = uploadStore.companion else { return }
            Task { do { openURL(try await api.krogerConnect(chain: store.chain)) } catch { failed(error.localizedDescription) } }
        }
    }
}

/// Kroger's pages, on the whole grocery screen.
struct KrogerPages: ViewModifier {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.scenePhase) private var phase
    @Bindable var kroger: KrogerState
    let items: [GroceryList.Item]
    /// Opens the products by itself, once.
    let opens: Bool
    @State private var opened = false
    /// The list as it was when Find opened: added foods leave the list behind it.
    @State private var finding: [GroceryList.Item] = []

    func body(content: Content) -> some View {
        content
            // Back from Kroger's sign-in in Safari, it asks again.
            .task(id: phase) {
                guard phase == .active else { return }
                await kroger.check(uploadStore.companion)
                if opens, !opened, !items.isEmpty, kroger.status?.set_up == true { opened = true; kroger.shop() }
            }
            .onChange(of: kroger.place) { if kroger.place == .find { finding = items } }
            .sheet(item: $kroger.place, onDismiss: kroger.closed) { place in
                let connected = kroger.status?.connected == true
                switch place {
                case .store: KrogerStoreSheet(connected: connected) { await kroger.check(uploadStore.companion) }
                case .find: if let store = KrogerChoices.store() { KrogerFindSheet(items: finding.isEmpty ? items : finding, store: store, connected: connected) }
                }
            }
    }
}

struct KrogerStoreSheet: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    let connected: Bool
    let changed: () async -> Void
    @AppStorage(KrogerChoices.storeKey) private var storeData = Data()
    @AppStorage("krogerZip") private var zip = ""
    @State private var stores: [KrogerStore]?
    @State private var problem: String?
    @State private var isLooking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ZIP code", text: $zip).keyboardType(.numberPad).textContentType(.postalCode)
                    Button("Find Stores", systemImage: "magnifyingglass") { look() }.disabled(zip.count != 5 || isLooking)
                } footer: { Text("Kroger and its other stores within 20 miles. Only the ZIP code is sent.") }
                if let problem { Text(problem).foregroundStyle(.red) }
                if isLooking { ProgressView() }
                if let stores {
                    Section {
                        if stores.isEmpty { Text("No stores found near there.").foregroundStyle(.secondary) }
                        ForEach(stores) { s in
                            PickRow(title: s.name, detail: s.address, isOn: (try? JSONDecoder().decode(KrogerStore.self, from: storeData)) == s) {
                                storeData = (try? JSONEncoder().encode(s)) ?? Data()
                                dismiss()
                            }
                        }
                    }
                }
                if connected {
                    Section { Button("Disconnect My Kroger Account", role: .destructive) { disconnect() } } footer: { Text("Forgets the sign-in. What's in your cart stays there.") }
                }
            }
            .navigationTitle("Your Store").navigationBarTitleDisplayMode(.inline).keyboardDoneButton()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
    private func look() {
        guard let api = uploadStore.companion else { return }
        isLooking = true
        problem = nil
        Task { defer { isLooking = false }; do { stores = try await api.krogerStores(zip: zip) } catch { problem = error.localizedDescription } }
    }
    private func disconnect() {
        guard let api = uploadStore.companion else { return }
        Task { do { try await api.krogerDisconnect(); await changed(); dismiss() } catch { problem = error.localizedDescription } }
    }
}

/// Each food with a product picked for it: change it, set how many, or skip it, then add them to the cart in one tap.
struct KrogerFindSheet: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let items: [GroceryList.Item], store: KrogerStore, connected: Bool
    @AppStorage("krogerPickup") private var pickup = true
    @State private var found: [String: [KrogerProduct]] = [:]
    @State private var picks: [String: KrogerProduct] = [:]
    @State private var counts: [String: Int] = [:]
    @State private var skipped: Set<String> = []
    @State private var problem: String?
    @State private var isSending = false
    @State private var unsure = false
    @State private var added: Int?
    @State private var cid = UUID().uuidString.lowercased()

    private var chosen: [(item: GroceryList.Item, product: KrogerProduct)] { items.compactMap { i in skipped.contains(i.id) ? nil : picks[i.id].map { (i, $0) } } }
    private var total: Double { chosen.reduce(0) { $0 + ($1.product.cost ?? 0) * Double(count($1.item)) } }

    var body: some View {
        NavigationStack {
            List {
                if let added {
                    ContentUnavailableView { Label("\(added) in Your Cart", systemImage: "cart.fill") } description: { Text("They're ticked off your list. Check out and pay at Kroger.") } actions: {
                        Button("Open My Cart") { openURL(KrogerChoices.cart(store)) }.buttonStyle(.borderedProminent)
                    }
                    if let problem { Text(problem).foregroundStyle(.orange) }
                } else {
                    if let problem { Text(problem).foregroundStyle(.red) }
                    Section { Picker("How", selection: $pickup) { Text("Pickup").tag(true); Text("Delivery").tag(false) }.pickerStyle(.segmented) } footer: {
                        Text("Check each product and how many. What you need is beside its name. Tap a product to change it.")
                    }
                    ForEach(items) { row($0) }
                    if !chosen.isEmpty { Section { LabeledContent("About", value: total.formatted(.currency(code: "USD"))) } footer: { Text("Prices at \(store.name) now, before tax. Kroger's cart has the final ones.") } }
                }
            }
            .disabled(isSending)
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .bottom) { if added == nil { sendBar } }
            .navigationTitle("Check Your Cart").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(added == nil ? "Cancel" : "Done") { dismiss() }.disabled(isSending) }
            }
            .task { await search() }
        }
        .interactiveDismissDisabled(isSending)
    }

    @ViewBuilder private func row(_ item: GroceryList.Item) -> some View {
        Section {
            if let list = found[item.id] {
                if let product = picks[item.id], !skipped.contains(item.id) {
                    NavigationLink { KrogerPickView(food: item.name, products: list, picked: product) { picks[item.id] = $0; fresh() } } label: { KrogerProductRow(product: product) }
                    Stepper(value: Binding(get: { count(item) }, set: { counts[item.id] = $0; fresh() }), in: 1...50) {
                        HStack { Text("Quantity \(count(item))"); Spacer(); Button("Skip", role: .destructive) { skipped.insert(item.id); fresh() }.buttonStyle(.borderless).accessibilityLabel("Skip \(item.name)") }
                    }
                } else if list.isEmpty { Text("Not found at this store.").foregroundStyle(.secondary) } else { Button("Skipped. Put It Back") { skipped.remove(item.id); fresh() }.font(.callout) }
            } else if problem == nil { ProgressView() } else { Text("Not looked up yet.").foregroundStyle(.secondary) }
        } header: { Text([item.name, item.amount].filter { !$0.isEmpty }.joined(separator: " · ")) }
    }

    private func count(_ item: GroceryList.Item) -> Int { counts[item.id] ?? picks[item.id].map { KrogerChoices.count(item.buy, size: $0.size) } ?? 1 }

    /// The one button that puts it all in the cart, or what's in the way of it.
    private var sendBar: some View {
        VStack(spacing: 6) {
            if found.count < items.count {
                if problem == nil { ProgressView("Finding \(found.count + 1) of \(items.count)…") } else { Button("Try Again") { problem = nil; Task { await search() } }.buttonStyle(.borderedProminent) }
            } else if !connected {
                KrogerConnectButton(store: store) { problem = $0 }.buttonStyle(.borderedProminent)
                Text("Sign in once, then come back here to add these.").font(.caption).foregroundStyle(.secondary)
            } else if isSending { ProgressView("Adding to your cart…") } else {
                Button(unsure ? "Add Again" : "Add \(chosen.count) to My Kroger Cart", systemImage: "cart.badge.plus") { send() }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty)
            }
        }
        .controlSize(.large).frame(maxWidth: .infinity).padding(.vertical, 10).background(.bar)
    }

    /// A changed cart is another request, so it isn't taken for a repeat of the last one.
    private func fresh() { cid = UUID().uuidString.lowercased() }

    /// Four at a time: a week's list is thirty or more.
    private func search() async {
        guard let api = uploadStore.companion else { return }
        let store = store.id
        var left = items.filter { found[$0.id] == nil }[...]
        await withTaskGroup(of: (GroceryList.Item, Result<[KrogerProduct], any Error>).self) { group in
            func next() {
                guard let item = left.popFirst() else { return }
                group.addTask {
                    do { return (item, .success(item.name.count < 3 ? [] : try await api.krogerProducts(item.name, store: store))) } catch { return (item, .failure(error)) }
                }
            }
            for _ in 0..<4 { next() }
            for await (item, answer) in group {
                switch answer {
                case .success(let list):
                    found[item.id] = list
                    picks[item.id] = KrogerChoices.best(list, for: item.key)
                    next()
                case .failure(let error):
                    left = []
                    if !Task.isCancelled { problem = error.localizedDescription }
                }
            }
        }
    }

    private func send() {
        guard let api = uploadStore.companion else { return }
        // Kel looked in the cart and says to send it again.
        if unsure { fresh(); unsure = false }
        isSending = true
        problem = nil
        let sent = chosen, quantities = Dictionary(uniqueKeysWithValues: chosen.map { ($0.item.id, count($0.item)) }), cid = cid
        Task {
            defer { isSending = false }
            do {
                // Two foods with the same product are one line in the cart.
                let lines = Dictionary(sent.map { ($0.product.upc, quantities[$0.item.id] ?? 1) }, uniquingKeysWith: +).sorted { $0.key < $1.key }.map { KrogerCartItem(upc: $0.key, quantity: min($0.value, 50)) }
                _ = try await api.krogerAdd(lines, pickup: pickup, cid: cid)
                sent.forEach { KrogerChoices.remember($0.product.upc, for: $0.item.key) }
                added = sent.count
            } catch {
                unsure = (error as? KrogerError)?.kind == .unsure
                problem = error.localizedDescription
                return
            }
            do { _ = try await copy.save(.groceryCart(sent.map(\.item.id))) } catch { problem = "They're in your cart, but couldn't be ticked off your list. Tick them yourself so they aren't added twice." }
        }
    }
}

private struct KrogerProductRow: View {
    let product: KrogerProduct
    var body: some View {
        HStack {
            AsyncImage(url: product.image.flatMap(URL.init)) { $0.resizable().scaledToFit() } placeholder: { Color.secondary.opacity(0.1) }.frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(product.name).lineLimit(2)
                HStack(spacing: 6) {
                    if let cost = product.cost { Text(cost, format: .currency(code: "USD")).foregroundStyle(product.promo == nil ? Color.secondary : .green) }
                    Text([product.size, product.aisle ?? "", product.isOut ? "Out of stock" : product.stock == "LOW" ? "Low stock" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(product.isOut ? .orange : .secondary)
                }
                .font(.caption)
            }
        }
    }
}

private struct KrogerPickView: View {
    @Environment(\.dismiss) private var dismiss
    let food: String, products: [KrogerProduct], picked: KrogerProduct
    let pick: (KrogerProduct) -> Void
    var body: some View {
        List(products) { p in
            Button { pick(p); dismiss() } label: {
                HStack { KrogerProductRow(product: p); Spacer(); if p == picked { Image(systemName: "checkmark").foregroundStyle(.tint) } }.contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(p == picked ? .isSelected : [])
        }
        .navigationTitle(food).navigationBarTitleDisplayMode(.inline)
    }
}
#endif
