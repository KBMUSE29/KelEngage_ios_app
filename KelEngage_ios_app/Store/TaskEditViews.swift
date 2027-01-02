import SwiftUI

// Adding and editing to-dos and steps, checklists, Next Action and Waiting, as Engage web's sheets do. Every sheet saves with
// SaveFormButton, so what Kel typed stays when a save doesn't go through.

/// One or several choices as small buttons in a row that scrolls sideways.
struct ChipRow<ID: Hashable>: View {
    let options: [(id: ID, label: String)]
    let isOn: (ID) -> Bool
    let tap: (ID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(options, id: \.id) { option in
                    let on = isOn(option.id)
                    Button(option.label) { tap(option.id) }
                        .buttonStyle(.bordered)
                        .tint(on ? .accentColor : .secondary)
                        .fontWeight(on ? .semibold : .regular)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// A day picked with one tap or from the calendar; "" is none.
struct DayField: View {
    let title: String
    @Binding var day: String
    let quick: [TaskFormData.Day]
    /// The calendar hides behind a Pick… chip until it's needed.
    var isCompact = false
    @State private var isPicking = false

    var body: some View {
        let showsCalendar = !isCompact || isPicking || (!day.isEmpty && !quick.contains { $0.day == day })
        ChipRow(options: [("", "None")] + quick.map { ($0.day, $0.label) } + (isCompact ? [("pick", "Pick…")] : []),
                isOn: { $0 == "pick" ? showsCalendar : $0 == day && !(isCompact && showsCalendar) },
                tap: { if $0 == "pick" { isPicking = true; if day.isEmpty { day = ISO8601.localDay() } } else { isPicking = false; day = $0 } })
        if showsCalendar { DatePicker(day.isEmpty ? "Pick a day" : title, selection: Binding(get: { DayText.date(day) ?? .now }, set: { day = ISO8601.localDay($0) }), displayedComponents: .date)
            .foregroundStyle(day.isEmpty ? .secondary : .primary) }
    }

    /// Follow-up days for something handed to someone else.
    static func followUps(_ today: String = ISO8601.localDay()) -> [TaskFormData.Day] {
        [.init(label: "Tomorrow", day: Days.adding(1, to: today)), .init(label: "In 3 days", day: Days.adding(3, to: today)), .init(label: "In a week", day: Days.adding(7, to: today))]
    }
}

struct WaitingFields: View {
    @Binding var waiting: WaitingOn
    var body: some View {
        TextField("Who are you waiting on?", text: $waiting.person).textContentType(.name)
        Text("Follow up").foregroundStyle(.secondary)
        DayField(title: "Follow up", day: $waiting.followUp, quick: DayField.followUps())
    }
}

/// Everything about a task but its title.
struct TaskFields: View {
    @Binding var form: TaskForm
    let options: TaskFormData
    /// A briefing's to-do may take its day into a project, as on the web.
    var keepsDue = false
    /// Add To-Do shows the day and the project itself, above More.
    var isMore = false

    var body: some View {
        Section("How Long?") {
            let times = options.times + (form.minutes > 0 && !options.times.contains(form.minutes) ? [form.minutes] : [])
            ChipRow(options: [(0, "Any")] + times.map { ($0, DayText.minutes($0)) }, isOn: { $0 == form.minutes }, tap: { form.minutes = $0 })
        }
        Section("Where?") {
            ChipRow(options: options.places.map { ($0, $0.capitalized) }, isOn: form.places.contains) { place in
                if form.places.contains(place) { form.places.removeAll { $0 == place } } else { form.places.append(place) }
            }
        }
        if !isMore, form.project_id.isEmpty || keepsDue {
            Section("Due") { DayField(title: "Due", day: $form.due, quick: options.quick_dues) }
        }
        if !isMore, form.project_id.isEmpty { Section("Priority") { ChipRow(options: Priority.allCases.map { ($0.rawValue, $0.label) }, isOn: { $0 == form.priority }, tap: { form.priority = $0 }) } }
        Section {
            if !isMore { ProjectPicker(form: $form, options: options) }
            if form.project_id.isEmpty {
                Picker("Repeat", selection: $form.repeat_unit) {
                    Text("No").tag("")
                    Text("Days").tag("days")
                    Text("Weeks").tag("weeks")
                    Text("Months").tag("months")
                }
                if !form.repeat_unit.isEmpty {
                    Stepper("Every \(Int(form.repeat_every)) \(form.repeat_every == 1 ? String(form.repeat_unit.dropLast()) : form.repeat_unit)", value: $form.repeat_every, in: 1...99)
                }
            }
        } footer: {
            if !isMore, !form.project_id.isEmpty { Text((form.project_id == options.form.project_id ? "" : "It goes to the end of that plan. ") + "Project steps don't repeat\(keepsDue ? "" : " or have a due day").") }
        }
        Section("Notes") {
            TextField("Notes", text: $form.notes, axis: .vertical).lineLimit(2...10)
            TextField("Link (https://…)", text: $form.link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }
}

private struct ProjectPicker: View {
    @Binding var form: TaskForm
    let options: TaskFormData

    var body: some View {
        Picker("Project", selection: $form.project_id) {
            Text("None (one-off)").tag("")
            ForEach(options.projects) { Text($0.name).tag($0.id) }
        }
    }
}

/// Details › Edit.
struct TaskEditSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var options: TaskFormData?
    @State private var form = TaskForm()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let options {
                    TextField("Task", text: $form.title, axis: .vertical).font(.headline)
                    if let problem { Text(problem).foregroundStyle(.red) }
                    TaskFields(form: $form, options: options)
                } else { Text("That task isn't in Kel Engage anymore.").foregroundStyle(.secondary) }
            }
            .navigationTitle("Edit").navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let options {
                        SaveFormButton(problem: $problem) { .taskEdit(id, form, was: options.form) } done: { _ in dismiss() }.disabled(form == options.form)
                    }
                }
            }
            .onAppear {
                guard options == nil else { return }
                options = copy.ask("taskForm", id, as: TaskFormData?.self) ?? nil
                form = options?.form ?? form
            }
        }
        .interactiveDismissDisabled(options.map { $0.form != form } ?? false)
    }
}

/// Add a to-do, a project's step, or a briefing item: the words, the day and the project, with the rest behind More.
struct AddTaskSheet: View {
    enum Source: Equatable { case todo, step(project: String), briefing(ref: String) }
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    var source = Source.todo
    @State private var options: TaskFormData?
    @State private var form = TaskForm()
    @State private var first = false
    @State private var next = false
    @State private var isWaiting = false
    @State private var showsMore = false
    @State private var waiting = WaitingOn()
    @State private var problem: String?
    /// One id for this sheet, so a second try can't add it twice.
    @State private var id = StoreCopy.newID("t")
    @FocusState private var isFocused: Bool

    /// The day and time at the end of what's typed; a tap sets them, so nothing is guessed into the to-do.
    private struct Heard: Decodable {
        let title: String, due: String?, minutes: Double?
        var label: String {
            let today = ISO8601.localDay()
            let day = due.map { $0 == today ? "Today" : $0 == Days.adding(1, to: today) ? "Tomorrow" : DayText.short($0) ?? $0 }
            return "Set " + [day, minutes.map(DayText.minutes)].compactMap { $0 }.joined(separator: " · ")
        }
    }
    private var heard: Heard? {
        guard source == .todo, form.project_id.isEmpty, form.title.contains(" ") else { return nil }
        return copy.ask("readTodo", form.title, as: Heard.self).flatMap { $0.due == nil && $0.minutes == nil ? nil : $0 }
    }

    private var briefing: String? { if case .briefing(let ref) = source { ref } else { nil } }
    private var isEmpty: Bool { form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(source == .todo || briefing != nil ? "To-do" : "Step", text: $form.title, axis: .vertical).focused($isFocused)
                    if let heard = heard {
                        Button { form.title = heard.title; if let due = heard.due { form.due = due }; if let m = heard.minutes { form.minutes = m } } label: {
                            Label(heard.label, systemImage: "wand.and.stars")
                        }
                        .accessibilityHint("Sets it and takes the words out of the title")
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } footer: {
                    if options?.already == true { Text("This is already on your list.").foregroundStyle(.orange) }
                    else if let said = options?.said, !said.isEmpty { Text("The briefing said: \(said)") }
                }
                if let options {
                    if form.project_id.isEmpty || briefing != nil {
                        Section("Due") { DayField(title: "Due", day: $form.due, quick: options.quick_dues, isCompact: true) }
                    }
                    if form.project_id.isEmpty { Section("Priority") { ChipRow(options: Priority.allCases.map { ($0.rawValue, $0.label) }, isOn: { $0 == form.priority }, tap: { form.priority = $0 }) } }
                    Section {
                        ProjectPicker(form: $form, options: options)
                        if options.next_full == false { Toggle("Next Action", isOn: $next).disabled(isWaiting) }
                    } footer: {
                        if !form.project_id.isEmpty { Text("Project steps don't repeat\(briefing != nil ? "" : " or have a due day").") }
                    }
                    if showsMore {
                        Section { Toggle(form.project_id.isEmpty ? "Top of the list" : "Make it the next step", isOn: $first) }
                        TaskFields(form: $form, options: options, keepsDue: briefing != nil, isMore: true)
                        if briefing == nil {
                            Section {
                                Toggle("Waiting on someone", isOn: $isWaiting)
                                if isWaiting { WaitingFields(waiting: $waiting) }
                            }
                        }
                    } else {
                        Section {
                            Button { withAnimation { showsMore = true } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("More").foregroundStyle(.primary)
                                        Text("Time, place, repeat, notes, link, top of the list, waiting").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.down").foregroundStyle(.secondary).accessibilityHidden(true)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(briefing != nil ? "Make a To-Do" : source == .todo ? "Add To-Do" : "Add Step").navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(title: "Add", problem: $problem) { request } done: { _ in dismiss() }.disabled(isEmpty || options?.already == true)
                }
            }
            .onAppear {
                guard options == nil else { return }
                options = switch source {
                case .todo: copy.ask("taskForm", as: TaskFormData?.self) ?? nil
                case .step(let project): copy.ask("taskForm", "project:" + project, as: TaskFormData?.self) ?? nil
                case .briefing(let ref): copy.ask("briefingTodo", ref, as: TaskFormData.self)
                }
                form = options?.form ?? form
                isFocused = briefing == nil
                showsMore = !form.notes.isEmpty || !form.link.isEmpty   // a briefing's details are there to check
            }
            .onChange(of: isWaiting) { if isWaiting { next = false } }
        }
        .interactiveDismissDisabled(!isEmpty && briefing == nil)
    }

    private var request: StoreCopy.Save {
        if let briefing { return .briefingTodo(briefing, form, id: id, first: first, next: next) }
        return .taskAdd(form, id: id, first: first, next: next, waiting: isWaiting ? waiting : nil)
    }
}

/// Details › Waiting on Someone.
struct WaitSheet: View {
    @Environment(\.dismiss) private var dismiss
    let id: String, title: String
    @State private var waiting = WaitingOn()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { WaitingFields(waiting: $waiting) } header: { Text(title).lineLimit(2) } footer: { Text("It moves to Waiting, and comes back to its list when you mark it received.") }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Waiting On").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .taskWait(id, waiting) } done: { _ in dismiss() }
                        .disabled(waiting.person.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Actions › Next Action › Choose: up to seven, in Kel's order.
struct NextActionPicker: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var data: NextPickerData?
    @State private var picked: [NextPickerData.Row] = []
    @State private var search = ""
    @State private var problem: String?

    private var choices: [NextPickerData.Row] {
        ((data?.picked ?? []) + (data?.choices ?? [])).filter { row in
            !picked.contains(row) && (search.isEmpty || row.title.localizedStandardContains(search) || (row.project ?? "").localizedStandardContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let problem { Text(problem).foregroundStyle(.red) }
                Section {
                    if picked.isEmpty { Text("Nothing picked yet.").foregroundStyle(.secondary) }
                    ForEach(picked) { row in label(row) }
                        .onMove { picked.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { picked.remove(atOffsets: $0) }
                } header: { Text("Next Action · \(picked.count) of \(data?.max ?? 7)") }
                Section("Add") {
                    TextField("Search your tasks", text: $search).autocorrectionDisabled()
                    ForEach(choices.prefix(60)) { row in
                        Button { picked.append(row) } label: {
                            HStack { label(row); Spacer(); Image(systemName: "plus.circle.fill").foregroundStyle(.tint) }.contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(picked.count >= (data?.max ?? 7))
                    }
                    if choices.count > 60 { Text("Search to see more.").foregroundStyle(.secondary) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Next Action").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .nextSet(picked.map(\.id), was: data?.picked.map(\.id) ?? []) } done: { _ in dismiss() }
                        .disabled(data == nil || picked == data?.picked)
                }
            }
            .onAppear {
                guard data == nil else { return }
                data = copy.ask("nextPicker", as: NextPickerData.self)
                picked = data?.picked ?? []
            }
        }
        .interactiveDismissDisabled(data.map { $0.picked != picked } ?? false)
    }

    private func label(_ row: NextPickerData.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title)
            if let project = row.project, !project.isEmpty { Text(project).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Details › Checklist › Edit: rename, remove, reorder, clear what's ticked, or untick everything.
struct ChecklistEditor: View {
    @Environment(StoreCopy.self) private var copy
    @State private var model: DerivedModel<TaskDetail?>
    let id: String

    init(id: String) {
        self.id = id
        _model = State(initialValue: DerivedModel<TaskDetail?>("task", arg: id))
    }

    var body: some View {
        StoreGate(model: model) { task in ChecklistEditorList(id: id, items: task?.checklist ?? []) }
            .navigationTitle("Edit Checklist").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ChecklistEditorList: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let id: String
    let items: [TaskDetail.CheckItem]
    @State private var renaming: TaskDetail.CheckItem?
    @State private var text = ""
    @State private var dragged = DraggedOrder()

    var body: some View {
        List {
            Section {
                ForEach(dragged.sorted(items)) { item in
                    HStack {
                        Button { text = item.text ?? item.words; renaming = item } label: {
                            Text(item.words).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Changes the words")
                        Button("Remove", systemImage: "minus.circle.fill") { run(.checkRemove(id, item.id), "remove", item.id) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
                            .accessibilityLabel("Remove \(item.words)")
                    }
                }
                .draggable(items.map(\.id), move: save.map { save in { move in
                    let was = items.map(\.id)
                    dragged.save(move.shown, .checkOrder(id, move.shown, was: was), undo: .checkOrder(id, was, was: move.shown), with: save)
                } })
                AddCheckItem(id: id)
            } footer: { Text("Tap an item to change its words. Touch and hold to move it.") }
            Section {
                if items.contains(where: \.done) {
                    Button("Untick All", systemImage: "circle") { run(.checkUntick(id), "untick") }
                    Button("Clear Ticked Items", systemImage: "checkmark.circle") { run(.checkClear(id), "clear") }
                }
            }
        }
        .alert("Change Item", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Item", text: $text)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let item = renaming { save?.run(.checkRename(id, item.id, text, was: item.text ?? item.words)) } }
        }
    }

    private func run(_ request: StoreCopy.Save, _ op: String, _ item: String = "") {
        guard let save else { return }
        if let undo = copy.checklistUndo(id, op, item: item) { save.run(request, undo: undo) } else { save.run(request) }
    }
}

/// A line at the end of a checklist; several lines pasted at once become several items.
struct AddCheckItem: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let id: String
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        if save != nil {
            HStack {
                TextField("Add an item", text: $text, axis: .vertical).lineLimit(1...4)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SaveFormButton(title: "Add", problem: $problem) { .checkAdd(id, text) } done: { _ in text = "" }.buttonStyle(.borderless)
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
    }
}
