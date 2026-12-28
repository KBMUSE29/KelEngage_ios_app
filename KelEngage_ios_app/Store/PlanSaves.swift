import SwiftUI

/// A change to the training plan, a recipe or the Card Palace: the rules' name for it (derive-plan.js) and what it carries.
struct StoreChange: Equatable {
    let kind: String
    var id = ""
    var data: JSONValue?
    /// The new entry's id, when it makes one.
    var newID: String?
    /// It only makes new documents, so it can be kept here with no signal. Anything that changes a saved plan, recipe or
    /// palace needs a connection (never-happen #2).
    var canWait = false
    var label: String?
}

/// One workout as the editor's form (KH's ItemDraft).
struct PlanDraft: Codable, Equatable, Hashable {
    var id: String, day: String, activity: String, minutes: String, sets: String, reps: String, note: String
    var skipped: Bool?
}
struct GoalForm: Codable, Equatable {
    var id: String, name: String, type: String, date: String, detail: String
}
struct ScheduleForm: Codable, Equatable {
    var days: String, minutes: String, pattern: String, notes: String
}
struct RecipeForm: Codable, Equatable {
    var name = "", servings = "1", ingredients = "", steps = "", calories = "", protein = "", carbs = "", fat = "", tags = "", notes = ""
}
/// One ingredient with its own numbers; `per` is one unit of `qty`.
struct RecipeItem: Codable, Equatable, Identifiable {
    struct Per: Codable, Equatable { var calories: Double, p: Double, c: Double, f: Double }
    var id: String, name: String, qty: Double, unit: String, per: Per
}

extension JSONValue {
    static func from(_ value: some Encodable) -> JSONValue? {
        (try? JSONEncoder().encode(value)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }
}

extension StoreCopy.Save {
    private static func fields(_ value: some Encodable, _ more: [String: JSONValue?] = [:]) -> JSONValue {
        .object((JSONValue.from(value)?.object ?? [:]).merging(more.compactMapValues { $0 }) { $1 })
    }

    // Training. `was`: the form as it was opened, so a newer version is never written over.
    static func planItem(_ draft: PlanDraft, was: PlanDraft?) -> Self {
        .change(.init(kind: "plan_item", id: draft.id, data: fields(draft, ["adding": .bool(was == nil), "was": was.flatMap(JSONValue.from)])))
    }
    /// Undo of a check-off and of a workout's Done.
    static func uncheck(_ id: String) -> Self { .change(.init(kind: "uncheck", id: id)) }
    static func planUndone(_ id: String) -> Self { .change(.init(kind: "plan_undone", id: id)) }
    static func planRemove(_ id: String) -> Self { .change(.init(kind: "plan_remove", id: id)) }
    static func planRestore(_ draft: PlanDraft) -> Self {
        .change(.init(kind: "plan_restore", id: draft.id, data: .object(["draft": JSONValue.from(draft) ?? .null])))
    }
    static func planMove(_ id: String, to day: String) -> Self { .change(.init(kind: "plan_move", id: id, data: .object(["day": .string(day)]))) }
    static func planCopy(_ id: String, to day: String, copy: String) -> Self {
        .change(.init(kind: "plan_copy", id: id, data: .object(["day": .string(day), "copy_id": .string(copy)])))
    }
    static func planSkip(_ id: String, _ on: Bool) -> Self { .change(.init(kind: "plan_skip", id: id, data: .object(["on": .bool(on)]))) }
    static func planWatch(_ id: String, entry: String) -> Self { .change(.init(kind: "plan_watch", id: id, newID: entry, canWait: true)) }
    static func goal(_ goal: GoalForm, was: GoalForm?) -> Self {
        .change(.init(kind: "goal_save", id: goal.id, data: fields(goal, ["adding": .bool(was == nil), "was": was.flatMap(JSONValue.from)])))
    }
    static func goalRemove(_ id: String) -> Self { .change(.init(kind: "goal_remove", id: id)) }
    static func schedule(_ form: ScheduleForm, was: ScheduleForm) -> Self {
        .change(.init(kind: "schedule_save", data: fields(form, ["was": JSONValue.from(was)])))
    }

    static func planDraft(_ draft: PlanAnswer) -> Self { .change(.init(kind: "plan_draft", id: draft.id, data: JSONValue.from(draft.data))) }

    // Recipes
    static func recipe(_ id: String, _ form: RecipeForm, was: RecipeForm?, ai: Bool = false) -> Self {
        let data = JSONValue.object(["form": JSONValue.from(form) ?? .null, "was": was.flatMap(JSONValue.from) ?? .null, "ai": .bool(ai)])
        return was == nil ? .change(.init(kind: "recipe_add", id: id, data: data, canWait: true, label: "Recipe: \(form.name)"))
            : .change(.init(kind: "recipe_edit", id: id, data: data))
    }
    static func recipeCopy(_ id: String, copy: String, name: String) -> Self {
        .change(.init(kind: "recipe_copy", id: id, data: .object(["copy_id": .string(copy)]), canWait: true, label: "Recipe: \(name) (copy)"))
    }
    static func recipeRemove(_ id: String) -> Self { .change(.init(kind: "recipe_remove", id: id)) }
    static func recipeRestore(_ id: String) -> Self { .change(.init(kind: "recipe_restore", id: id)) }
    static func recipeLog(_ id: String, date: String, servings: Double) -> Self {
        .change(.init(kind: "recipe_log", id: id, data: .object(["date": .string(date), "servings": .number(servings)]),
                      newID: UUID().uuidString.lowercased(), canWait: true))
    }
    /// With its ingredients; `saveBack` also keeps the amounts in the recipe (that needs a connection).
    static func recipeLog(_ id: String, date: String, items: [RecipeItem], was: JSONValue?, saveBack: Bool) -> Self {
        .change(.init(kind: "recipe_log", id: id, data: .object(["date": .string(date), "items": JSONValue.from(items) ?? .array([]),
                                                                 "was": was ?? .null, "save_back": .bool(saveBack)]),
                      newID: UUID().uuidString.lowercased(), canWait: !saveBack))
    }
}

/// Where a room is on its floor's map, in grid squares; z is its place in the stack.
struct PalaceRect: Codable, Equatable {
    var x: Double?, y: Double?, w: Double?, h: Double?, z: Double?
}
struct RoomForm: Codable, Equatable {
    var name: String, floor: String, type: String, spots: [String: String]
}

// Card Palace. `palace`: the one on screen, so nothing lands in another made primary since.
extension StoreCopy.Save {
    private static func palace(_ kind: String, _ palace: String?, _ id: String = "", _ data: [String: JSONValue?] = [:]) -> Self {
        .change(.init(kind: kind, id: id, data: .object(data.merging(["palace": palace.map(JSONValue.string)]) { $1 }.compactMapValues { $0 })))
    }
    static func palaceSetup(_ names: [String]) -> Self {
        palace("palace_setup", nil, "", ["names": .array(names.map(JSONValue.string)), "new_palace": .string(StoreCopy.newID("pal"))])
    }
    static func palaceAdd(_ name: String) -> Self { palace("palace_add", nil, StoreCopy.newID("pal"), ["name": .string(name)]) }
    static func palaceRename(_ id: String, _ name: String) -> Self { palace("palace_rename", nil, id, ["name": .string(name)]) }
    static func palacePrimary(_ id: String) -> Self { palace("palace_primary", nil, id) }
    static func palaceDelete(_ id: String) -> Self { palace("palace_delete", nil, id) }
    static func floorAdd(_ name: String, in p: String) -> Self { palace("floor_add", p, "", ["name": .string(name)]) }
    static func floorRename(_ id: String, _ name: String, was: String, in p: String) -> Self {
        palace("floor_rename", p, id, ["name": .string(name), "was": .string(was)])
    }
    static func floorMove(_ id: String, up: Bool, in p: String) -> Self { palace("floor_move", p, id, ["dir": .number(up ? -1 : 1)]) }
    static func roomAdd(_ id: String, name: String, floor: String, type: String, in p: String) -> Self {
        palace("room_add", p, id, ["name": .string(name), "floor": .string(floor), "type": .string(type)])
    }
    static func roomEdit(_ id: String, _ form: RoomForm, was: RoomForm, in p: String) -> Self {
        palace("room_edit", p, id, ["form": JSONValue.from(form), "was": JSONValue.from(was)])
    }
    static func roomRemove(_ id: String, in p: String) -> Self { palace("room_remove", p, id) }
    static func roomMove(_ id: String, to: String, in p: String) -> Self { palace("room_move", p, id, ["to": .string(to)]) }
    static func floorMap(_ floor: String, _ rects: [String: PalaceRect], was: [String: PalaceRect], in p: String) -> Self {
        palace("floor_map", p, floor, ["rects": JSONValue.from(rects), "was": JSONValue.from(was)])
    }
    /// `unlock` only ever raises it (a perfect run).
    static func palaceLevel(_ level: Int, unlock: Bool = false, in p: String) -> Self {
        palace("palace_level", p, "", ["level": .number(Double(level)), "unlock": .bool(unlock)])
    }
    static func palaceStart(_ room: String, in p: String) -> Self { palace("palace_start", p, room) }
    /// `of`: "card", "rank" or "suit".
    static func palaceWords(_ of: String, _ id: String, _ text: String, was: String, in p: String) -> Self {
        palace("palace_words", p, id, ["of": .string(of), "text": .string(text), "was": .string(was)])
    }
    static func palaceRun(level: Int, deal: JSONValue, placed: [String: String], seconds: Int, date: String, in p: String) -> Self {
        .change(.init(kind: "palace_run", data: .object(["palace": .string(p), "level": .number(Double(level)), "deal": deal, "placed": JSONValue.from(placed) ?? .null,
                                                         "seconds": .number(Double(seconds)), "date": .string(date)]),
                      newID: StoreCopy.newID("pr"), canWait: true, label: "Card Palace run, level \(level)"))
    }
}

/// Saves a form and closes it only when that worked, so nothing typed is lost to a missing connection.
struct SaveFormButton: View {
    @Environment(StoreCopy.self) private var copy
    var title = "Save"
    @Binding var problem: String?
    let request: () -> StoreCopy.Save
    let done: (String?) -> Void
    @State private var saving = false

    var body: some View {
        if saving {
            ProgressView()
        } else {
            Button(title) {
                saving = true
                problem = nil
                // Ends typing, so letters (or an autocorrection) still on their way are in what's saved, not lost after it.
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                #endif
                Task {
                    defer { saving = false }
                    try? await Task.sleep(for: .milliseconds(50))
                    let request = request()
                    // Another save is finishing.
                    while copy.isSaving { try? await Task.sleep(for: .milliseconds(100)) }
                    do {
                        done(try await copy.save(request))
                    } catch let error as CompanionAPI.APIError {
                        if case .temporary = error { problem = "Saving needs a connection. Your changes are still here." } else { problem = error.localizedDescription }
                    } catch StoreCopy.SaveError.offline {
                        problem = "Saving needs a connection. Your changes are still here."
                    } catch {
                        problem = error.localizedDescription
                    }
                }
            }
        }
    }
}
