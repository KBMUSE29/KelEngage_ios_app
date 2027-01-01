import Foundation
import Testing
@testable import KelEngage_ios_app

/// The meal plan, the grocery list and Kroger's answers. Made-up data only.
@MainActor
@Suite(.serialized, .enabled(if: Rules.shared.isAvailable)) struct MealPlanTests {
    private static let today = "2026-12-26"
    private static func s(_ v: String) -> JSONValue { .string(v) }
    private static func doc(_ path: String, _ data: [String: JSONValue]) -> (String, StoreDoc) {
        (path, StoreDoc(path: path, version: 1, data: .object(data.merging(["id": s(String(path.split(separator: "/")[1]))]) { a, _ in a })))
    }
    private static func recipe(_ id: String, _ name: String, servings: Double, _ lines: [String]) -> (String, StoreDoc) {
        doc("recipes/\(id)", ["name": s(name), "servings": .number(servings), "ingredients": .array(lines.map(s)), "steps": .array([s("Cook.")]),
                              "per_serving": .object(["calories": .number(600), "protein": .number(40), "carbs": .number(50), "fat": .number(20)])])
    }
    private static func meal(_ id: String, _ date: String, _ recipe: String?, make: Double = 4, _ more: [String: JSONValue] = [:]) -> (String, StoreDoc) {
        doc("planned_meals/\(id)", ["date": s(date), "name": s("Named \(id)"), "recipe_id": recipe.map(s) ?? .null, "make": .number(make), "eat": .number(1.5), "created": s(id), "shopped": .bool(false), "logged": .null, "removed": .bool(false)].merging(more) { $1 })
    }
    private static let chili = recipe("r1", "Chili", servings: 2, ["1 1/2 lb ground turkey", "1 (15 oz) can black beans, drained", "2 cloves garlic, minced", "1 tbsp olive oil", "Salt to taste"])
    private static let bowls = recipe("r2", "Bowls", servings: 4, ["8 oz ground turkey", "2-3 cloves garlic", "1/4 cup olive oil", "2 large tomatoes", "1 cup rice"])
    private static func docs(_ more: [(String, StoreDoc)] = []) -> [String: StoreDoc] {
        Dictionary([doc("meta/settings", ["schema_version": .number(2), "store": .object(["switched": s("2026-12-23T00:00:00Z")])]), chili, bowls] + more, uniquingKeysWith: { $1 })
    }
    private func derive<T: Decodable>(_ name: String, _ docs: [String: StoreDoc], arg: String? = nil, as type: T.Type) throws -> T {
        // A new number each time: the rules cache the state by it.
        let fresh = StoreCopy(file: nil, isOn: { true }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        return try Rules.shared.derive(name, state: StoreCopy.state(from: docs), revision: fresh.revision, today: Self.today, arg: arg, as: type)
    }
    private func plan(_ save: StoreCopy.Save, _ docs: [String: StoreDoc]) throws -> StoreCopy.SavePlan {
        let copy = StoreCopy(file: nil, isOn: { true }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        return try StoreCopy.plan(save, state: StoreCopy.state(from: docs), revision: copy.revision, today: Self.today, now: Date(timeIntervalSince1970: 1_798_300_000))
    }
    /// `docs` with the save's ops in.
    private func after(_ save: StoreCopy.Save, _ docs: [String: StoreDoc]) throws -> [String: StoreDoc] {
        let p = try plan(save, docs)
        #expect(p.problem == nil && !p.ops.isEmpty)
        return WaitingSave(id: "w", schema: 2, ops: p.ops).applied(to: docs)
    }

    @Test func theWeekShowsKelsOwnCalories() throws {
        let p = try derive("mealPlan", Self.docs([Self.meal("a", Self.today, "r1"), Self.meal("b", "2026-12-28", nil), Self.meal("c", "2026-12-25", "r2"), Self.meal("d", "2027-01-05", "r2"), Self.meal("e", Self.today, "gone")]), as: MealPlan.self)
        #expect(p.days.count == 7 && p.days[0].calories == 900 && p.days[0].meals.count == 2 && p.days[0].meals[1].calories == nil)
        #expect(p.earlier.map(\.id) == ["c"] && p.later.map(\.id) == ["d"] && p.to_shop == 2)
    }

    @Test func aPlannedMealIsKeptWithNoSignalAndLoggedOnce() throws {
        let add = StoreCopy.Save.planMeal(date: "2026-12-26", recipe: "r1", name: "Chili", make: 4, eat: 1)
        #expect(add.canWait && !StoreCopy.Save.plannedMealLog("a").canWait)
        var docs = try after(add, Self.docs())
        let id = try #require(derive("mealPlan", docs, as: MealPlan.self).days[0].meals.first?.id)
        let ops = try plan(.plannedMealLog(id), docs).ops
        let entry = try #require(ops.first { WaitingSave.path($0)?.hasPrefix("entries/") == true }?.object?["data"]?.object)
        #expect(entry["calories"] == .number(600) && entry["date"] == Self.s("2026-12-26"))
        docs = try after(.plannedMealLog(id), docs)
        #expect(try derive("mealPlan", docs, as: MealPlan.self).days[0].meals.first?.logged == true)
        #expect(try plan(.plannedMealLog(id), docs).ops.isEmpty)
        #expect(try plan(.plannedMealLog("z"), Self.docs([Self.meal("z", "2026-12-28", "r1")])).problem != nil)
        #expect(try plan(.planMeal(date: "2026-12-32", recipe: nil, name: "x", make: 4, eat: 1), Self.docs()).problem != nil)
    }

    @Test func ingredientsAreScaledAndAddedUp() throws {
        let docs = Self.docs([Self.meal("a", Self.today, "r1"), Self.meal("b", "2026-12-28", "r2")])
        let need = try derive("toShop", docs, as: ToShop.self)
        let by = Dictionary(uniqueKeysWithValues: need.items.map { ($0.id, $0) })
        // Chili doubled (3 lb) and 8 oz for the bowls.
        #expect(by["ground turkey"]?.amount == "3 ½ lb")
        #expect(by["ground turkey"]?.meals == "Chili, Bowls")
        #expect(by["black bean"]?.name == "black beans" && by["black bean"]?.amount == "2 cans")
        #expect(by["garlic"]?.amount == "7 cloves" && by["tomato"]?.amount == "2" && by["rice"]?.amount == "1 cup")
        #expect(by["salt"]?.basic == true && by["salt"]?.amount == "" && need.items.filter(\.basic).count == 1)
        #expect(by["olive oil"]?.amount.hasSuffix("cup") == true)
    }

    @Test func theListTakesOnlyWhatsPickedAndAddsToWhatsThere() throws {
        var docs = Self.docs([Self.meal("a", Self.today, "r1"), Self.meal("b", "2026-12-28", "r2")])
        docs = try after(.groceriesFromPlan(meals: ["a"], items: ["ground turkey", "garlic"], id: "gr-1"), docs)
        #expect(try derive("groceries", docs, as: GroceryList.self).items.map(\.name) == ["garlic", "ground turkey"])
        #expect(try derive("toShop", docs, as: ToShop.self).items.first { $0.id == "garlic" }?.on_list == true)
        // The same meal isn't added twice.
        #expect(try plan(.groceriesFromPlan(meals: ["a"], items: ["garlic"], id: "gr-2"), docs).problem != nil)
        docs = try after(.groceriesFromPlan(meals: ["b"], items: ["garlic"], id: "gr-3"), docs)
        let list = try derive("groceries", docs, as: GroceryList.self).items
        #expect(list.count == 2 && list[0].amount == "7 cloves" && list[0].meals == "Chili, Bowls")
        docs = try after(.groceryCart([list[0].id]), docs)
        docs = try after(.groceryClear, docs)
        #expect(try derive("groceries", docs, as: GroceryList.self).items.map(\.name) == ["ground turkey"])
        #expect(docs.values.filter { $0.collection == "groceries" }.count == 2)   // marked, never deleted
    }

    @Test func whatKelTypesKeepsItsAmount() throws {
        for (text, name, amount) in [("2 lb apples", "apples", "2 lb"), ("Milk", "Milk", ""), ("3 bananas", "bananas", "3"), ("half-and-half", "half-and-half", ""), ("1 can", "can", "1")] {
            let item = try #require(derive("groceries", after(.groceryAdd(text), Self.docs()), as: GroceryList.self).items.first)
            #expect(item.name == name && item.amount == amount, "\(text)")
        }
        #expect(StoreCopy.Save.groceryAdd("Milk").canWait)

    }

    @Test func claudesDinnersAreCheckedAndOnlyKeptOnesSaved() throws {
        let answer = #"[{"day":"2026-12-28","recipe":{"name":"Tacos","servings":4,"ingredients":["1 lb beef"],"steps":["Cook."],"per_serving":{"calories":550,"protein":35,"carbs":40,"fat":22},"tags":[],"notes":""}},{"day":"2026-12-27","recipe_id":"r1"},{"day":"2026-12-29","recipe_id":"made-up"},{"day":"2026-12-30","recipe":{"name":"","ingredients":[],"steps":[]}}]"#
        let drafts = try derive("mealsPreview", Self.docs(), arg: answer, as: [DinnerDraft].self)
        #expect(drafts.map(\.name) == ["Chili", "Tacos"] && drafts[0].form == nil && drafts[1].recipe_id == nil)
        let ops = try plan(.dinners([drafts[1]], make: 5, id: "pm-9"), Self.docs()).ops
        #expect(ops.compactMap(WaitingSave.path) == ["recipes/pm-9-r0", "planned_meals/pm-9-0"])
        #expect(ops[0].object?["data"]?.object?["source"] == Self.s("ai") && ops[1].object?["data"]?.object?["make"] == .number(5))
        #expect(try plan(.dinners([], make: 5, id: "pm-9"), Self.docs()).problem != nil)
    }

    #if os(iOS)
    @Test func krogersProblemsSaySoPlainly() {
        #expect(KrogerError.from(status: 200, body: "") == nil)
        #expect(KrogerError.from(status: 404, body: "")?.kind == .notSetUp && KrogerError.from(status: 503, body: #"{"error":"kroger not set up"}"#)?.kind == .notSetUp)
        #expect(KrogerError.from(status: 409, body: #"{"error":"kroger not connected"}"#)?.kind == .notConnected)
        for status in [409, 502] { #expect(KrogerError.from(status: status, body: #"{"error":"cart unsure"}"#)?.kind == .unsure) }
        #expect(KrogerError.from(status: 502, body: #"{"error":"kroger refused the items"}"#)?.kind == .other)
    }

    @Test func enoughPackagesAreSuggested() throws {
        func n(_ text: String, _ size: String) throws -> Int {
            KrogerChoices.count(try #require(derive("groceries", after(.groceryAdd(text), Self.docs()), as: GroceryList.self).items.first).buy, size: size)
        }
        #expect(try n("3 lb potatoes", "1 lb") == 3 && n("3 lb potatoes", "5 lb") == 1 && n("24 oz kielbasa", "14 oz") == 2)
        #expect(try n("2 cans white beans", "15 oz") == 2 && n("8 cups broth", "32 fl oz") == 2 && n("4 avocados", "1 each") == 4)
        #expect(try n("3 eggs", "12 ct") == 1 && n("3 cloves garlic", "1 each") == 1 && n("4 carrots", "2 lb") == 1 && n("Milk", "1 gal") == 1)
        #expect(KrogerChoices.term("Justin\u{2019}s peanut butter") == "Justin's peanut butter")
    }

    @Test func theProductPickedLastComesBackWhileItsInStock() throws {
        let defaults = try #require(UserDefaults(suiteName: "kroger-tests"))
        defer { defaults.removePersistentDomain(forName: "kroger-tests") }
        func p(_ upc: String, _ stock: String? = "HIGH") -> KrogerProduct { .init(upc: upc, name: upc, brand: "", size: "", price: 2, promo: nil, image: nil, aisle: nil, stock: stock) }
        #expect(KrogerChoices.best([p("1", "TEMPORARILY_OUT_OF_STOCK"), p("2")], for: "bean", defaults)?.upc == "2")
        KrogerChoices.remember("3", for: "bean", defaults)
        #expect(KrogerChoices.best([p("1"), p("3")], for: "bean", defaults)?.upc == "3")
        #expect(KrogerChoices.best([p("1"), p("3", "TEMPORARILY_OUT_OF_STOCK")], for: "bean", defaults)?.upc == "1")
        #expect(KrogerChoices.best([], for: "bean", defaults) == nil)
        #expect(KrogerChoices.cart(.init(id: "1", name: "", chain: "KING SOOPERS", address: "")).host() == "www.kingsoopers.com" && KrogerChoices.cart(nil).host() == "www.kroger.com")
    }
    #endif

    @Test func groceriesKeepKelsOrderWithHighFirst() throws {
        var docs = Self.docs()
        for name in ["Apples", "Bread", "Milk"] { docs = try after(.groceryAdd(name), docs) }
        func list() throws -> [GroceryList.Item] { try derive("groceries", docs, as: GroceryList.self).items }
        #expect(try list().map(\.name) == ["Apples", "Bread", "Milk"])
        let was = try list().map(\.id), moved = [was[2], was[0], was[1]]
        docs = try after(.groceriesMoved(moved, was: was, item: was[2], priority: .normal), docs)
        #expect(try list().map(\.id) == moved)
        docs = try after(.groceryPriority(was[1], .high), docs)
        #expect(try list().map(\.name) == ["Bread", "Milk", "Apples"] && list()[0].priority == "high")
        #expect(try plan(.groceriesMoved(was, was: was, item: was[0], priority: .normal), docs).problem != nil)   // the list changed since
    }
}
