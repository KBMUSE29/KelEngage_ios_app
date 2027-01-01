import Foundation

// Changing tasks, checklists, Next Action, projects, briefing items, targets and streaks (Kel's picks, 2026-12-30). The
// rules (derive-tasks.js) work out every op; an edit carries `was`, the form as it opened, so nothing newer is written over.

/// A to-do or step as the editor shows it.
struct TaskForm: Codable, Equatable {
    var title = "", notes = "", due = "", minutes = 0.0, places: [String] = [], link = "", repeat_unit = "", repeat_every = 1.0, project_id = "", priority = ""
}

/// What `KEPhone.taskForm` and `KEPhone.briefingTodo` return: the form, and what its pickers offer.
struct TaskFormData: Decodable, Equatable {
    struct Project: Decodable, Equatable, Identifiable { let id: String, name: String, group: String }
    struct Day: Decodable, Equatable, Identifiable { let label: String, day: String; var id: String { label } }
    let form: TaskForm, projects: [Project], places: [String], times: [Double], quick_dues: [Day], next_full: Bool
    /// From a briefing item: what it said about when, its section, and whether it's already a to-do.
    var said: String? = nil, section: String? = nil, already: Bool? = nil
}

struct WaitingOn: Equatable { var person = "", followUp = "" }

struct ProjectForm: Codable, Equatable { var name = "", group_id = "", link = "" }
struct ProjectFormData: Decodable {
    struct Group: Decodable, Identifiable { let id: String, name: String }
    let form: ProjectForm, groups: [Group], status: String
}

struct TargetsForm: Codable, Equatable { var calories = "", protein = "", carbs = "", fat = "", units = "imperial", goal = "" }
/// The calorie calculator's answers, as typed.
struct CalorieQuestions: Codable, Equatable { var height = "", age = "", sex = "", activity = "", weeks = "", goal: String? = nil, units: String? = nil }

struct NextPickerData: Decodable {
    struct Row: Decodable, Identifiable, Equatable { let id: String, title: String, project: String? }
    let max: Int, picked: [Row], choices: [Row]
}

struct ChecklistUndo: Decodable { let before: [JSONValue], after: [JSONValue] }

extension StoreCopy.Save {
    private static func strings(_ list: [String]) -> JSONValue { .array(list.map(JSONValue.string)) }
    private static func order(_ kind: String, _ id: String, _ ids: [String], was: [String]) -> Self {
        .change(.init(kind: kind, id: id, data: .object(["ids": strings(ids), "was": strings(was)])))
    }

    static func taskEdit(_ id: String, _ form: TaskForm, was: TaskForm) -> Self {
        .change(.init(kind: "task_edit", id: id, data: .object(["form": .from(form) ?? .null, "was": .from(was) ?? .null])))
    }
    /// A plain to-do (waiting on someone or not) only makes new documents, so it can wait for a signal; a step or a place in
    /// Next Action changes ones that exist.
    static func taskAdd(_ form: TaskForm, id: String, first: Bool = false, next: Bool = false, waiting: WaitingOn? = nil) -> Self {
        var data: [String: JSONValue] = ["form": .from(form) ?? .null, "first": .bool(first), "next": .bool(next)]
        if let waiting {
            data["waiting"] = .object(["person": .string(waiting.person), "follow_up": .string(waiting.followUp), "id": .string(id.replacingOccurrences(of: "t-", with: "w-"))])
        }
        return .change(.init(kind: "task_add", data: .object(data), newID: id, canWait: form.project_id.isEmpty && !next, label: "To-do: \(form.title)"))
    }
    static func taskRemove(_ id: String) -> Self { .change(.init(kind: "task_remove", id: id)) }
    static func taskRestore(_ id: String) -> Self { .change(.init(kind: "task_restore", id: id)) }
    static func taskWait(_ id: String, _ on: WaitingOn) -> Self {
        .change(.init(kind: "task_wait", id: id, data: .object(["person": .string(on.person), "follow_up": .string(on.followUp)]), newID: StoreCopy.newID("w")))
    }
    static func taskMove(_ id: String, toTop: Bool) -> Self { .change(.init(kind: "task_move", id: id, data: .object(["to": .string(toTop ? "top" : "bottom")]))) }
    static func waitingOrder(_ ids: [String], was: [String]) -> Self { order("waiting_order", "", ids, was: was) }
    static func allProjectsOrder(_ ids: [String], was: [String]) -> Self { order("all_projects_order", "", ids, was: was) }
    static func planOrder(_ project: String, _ ids: [String], was: [String]) -> Self { order("plan_order", project, ids, was: was) }
    static func projectsOrder(_ group: String, _ ids: [String], was: [String]) -> Self { order("projects_order", group, ids, was: was) }
    static let overdueToday = Self.change(.init(kind: "overdue_today"))
    /// `days`: each to-do's due day before it was moved to `today`.
    static func overdueUndo(_ days: [String: String], movedTo today: String) -> Self {
        .change(.init(kind: "overdue_undo", data: .object(["days": .object(days.mapValues(JSONValue.string)), "moved_to": .string(today)])))
    }

    static func checkAdd(_ task: String, _ text: String) -> Self {
        .change(.init(kind: "check_add", id: task, data: .object(["text": .string(text)]), newID: StoreCopy.newID("ck")))
    }
    static func checkRename(_ task: String, _ item: String, _ text: String, was: String) -> Self {
        .change(.init(kind: "check_rename", id: task, data: .object(["item": .string(item), "text": .string(text), "was": .string(was)])))
    }
    static func checkRemove(_ task: String, _ item: String) -> Self { .change(.init(kind: "check_remove", id: task, data: .object(["item": .string(item)]))) }
    static func checkOrder(_ task: String, _ ids: [String], was: [String]) -> Self { order("check_order", task, ids, was: was) }
    static func checkClear(_ task: String) -> Self { .change(.init(kind: "check_clear", id: task)) }
    static func checkUntick(_ task: String) -> Self { .change(.init(kind: "check_untick", id: task)) }
    static func checkRestore(_ task: String, _ undo: ChecklistUndo) -> Self {
        .change(.init(kind: "check_restore", id: task, data: .object(["before": .array(undo.before), "after": .array(undo.after)])))
    }

    static func nextSet(_ ids: [String], was: [String]) -> Self { order("next_set", "", ids, was: was) }
    static func next(_ id: String, _ on: Bool) -> Self { .change(.init(kind: "next_one", id: id, data: .object(["on": .bool(on)]))) }

    static func projectAdd(_ form: ProjectForm, id: String) -> Self {
        .change(.init(kind: "project_add", data: .object(["form": .from(form) ?? .null]), newID: id, canWait: true, label: "Project: \(form.name)"))
    }
    static func projectEdit(_ id: String, _ form: ProjectForm, was: ProjectForm) -> Self {
        .change(.init(kind: "project_edit", id: id, data: .object(["form": .from(form) ?? .null, "was": .from(was) ?? .null])))
    }
    static func projectStatus(_ id: String, _ status: String) -> Self { .change(.init(kind: "project_status", id: id, data: .object(["status": .string(status)]))) }

    static func briefingTodo(_ ref: String, _ form: TaskForm, id: String, first: Bool, next: Bool) -> Self {
        .change(.init(kind: "briefing_todo", data: .object(["ref": .string(ref), "form": .from(form) ?? .null, "first": .bool(first), "next": .bool(next)]), newID: id))
    }
    static func emailDone(_ ref: String) -> Self { .change(.init(kind: "email_done", id: ref)) }
    static func emailUndo(_ ref: String) -> Self { .change(.init(kind: "email_undo", id: ref)) }

    static func targets(_ form: TargetsForm, was: TargetsForm, calc: CalorieQuestions?) -> Self {
        .change(.init(kind: "targets", data: .object(["form": .from(form) ?? .null, "was": .from(was) ?? .null, "calc": calc.flatMap { .from($0) } ?? .null])))
    }
    static func dayDone(_ day: String, _ on: Bool) -> Self { .change(.init(kind: "day_done", id: day, data: .object(["on": .bool(on)]))) }
}

extension StoreCopy {
    /// One answer from the rules, on the copy as it is now. Nil when they can't say.
    func ask<T: Decodable>(_ name: String, _ arg: String = "", as type: T.Type) -> T? {
        try? Rules.shared.derive(name, state: state(), revision: revision, today: ISO8601.localDay(), arg: arg, as: type)
    }
    func ask<T: Decodable>(_ name: String, json: JSONValue, as type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(json) else { return nil }
        return ask(name, String(decoding: data, as: UTF8.self), as: type)
    }
    /// What puts a checklist back after `op` ("remove", "clear" or "untick").
    func checklistUndo(_ task: String, _ op: String, item: String = "") -> Save? {
        let arg = JSONValue.object(["id": .string(task), "op": .string(op), "item": .string(item)])
        return ask("checkUndo", json: arg, as: ChecklistUndo?.self).flatMap { $0 }.map { .checkRestore(task, $0) }
    }
}
