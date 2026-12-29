import SwiftUI

// MARK: - Pair

struct PairView: View {
    @Environment(WatchStore.self) private var store
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Kel Engage").font(.headline)
                Text("On the work page tap Devices › Pair a device, then enter the code.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Text(code.isEmpty ? "------" : code.padding(toLength: 6, withPad: "-", startingAt: 0))
                    .font(.title2.monospacedDigit())
                    .accessibilityLabel("Code \(code)")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "✓"], id: \.self) { key in
                        Button(key) { tap(key) }
                            .disabled(busy || (key == "✓" && code.count != 6))
                    }
                }
                if busy { ProgressView() }
                if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
                if store.server == .staging { Text("Staging").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func tap(_ key: String) {
        switch key {
        case "⌫": if !code.isEmpty { code.removeLast() }
        case "✓":
            busy = true
            Task {
                message = await store.pair(code: code)
                busy = false
                if message != nil { code = "" }
            }
        default: if code.count < 6 { code += key }
        }
    }
}

// MARK: - Now

struct NowView: View {
    @Environment(WatchStore.self) private var store
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                if let focus = store.snapshot?.focus, !focus.isEmpty {
                    Section("Week focus") { Text(focus) }
                }
                Section {
                    ForEach((store.snapshot?.todos ?? []).prefix(3)) { TaskRow(task: $0) }
                    Button("+ To-do") { adding = true }
                } header: {
                    Text("To-dos")
                }
                if let waiting = store.snapshot?.waiting, !waiting.isEmpty {
                    let overdue = waiting.filter { $0.overdue == true }.count
                    Text("Waiting on \(waiting.count)" + (overdue > 0 ? " · \(overdue) overdue" : ""))
                        .font(.footnote).foregroundStyle(overdue > 0 ? Color.orange : Color.secondary)
                }
                FreshnessLine()
            }
            .navigationTitle("Now")
            .sheet(isPresented: $adding) { AddTodoView() }
            .overlay {
                if store.snapshot == nil {
                    if store.isRefreshing { ProgressView() } else { Text("Open Kel Engage on your phone once so the lists reach the watch.").font(.footnote).multilineTextAlignment(.center) }
                }
            }
        }
    }
}

struct AddTodoView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var top = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                TextField("To-do", text: $title)
                Toggle("Top of list", isOn: $top)
                Button("Send") {
                    store.enqueue(.addTodo(title: title.trimmingCharacters(in: .whitespacesAndNewlines), top: top))
                    dismiss()
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .navigationTitle("To-do")
    }
}

// MARK: - Projects

struct ProjectsView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.snapshot?.groups ?? []) { group in
                    if let next = group.items.first {
                        Section(group.name) { TaskRow(task: next) }
                    }
                }
                FreshnessLine()
            }
            .navigationTitle("Projects")
        }
    }
}

// MARK: - Health

struct HealthView: View {
    @Environment(WatchStore.self) private var store
    @State private var weighing = false
    @State private var noting = false

    var body: some View {
        NavigationStack {
            List {
                if let health = store.snapshot?.health {
                    if let cal = health.calories, let eaten = cal.eaten {
                        CaloriesRow(eaten: eaten, target: cal.target)
                    }
                    intervals
                    if let plan = health.plan, !plan.isEmpty {
                        Section("Today's training") {
                            ForEach(plan) { item in PlanRow(item: item) }
                        }
                    }
                    Section {
                        Button("Weight") { weighing = true }
                        Button("Meal note") { noting = true }
                        if let recent = health.recent, !recent.isEmpty {
                            NavigationLink("Recent meals") { RecentMealsView(meals: recent) }
                        }
                    } footer: {
                        Text("These wait on your phone's Today for you to confirm.")
                    }
                } else {
                    intervals
                    Text("No health data yet. Open Kel Engage on your phone.").font(.footnote)
                }
                FreshnessLine()
            }
            .navigationTitle("Health")
            .sheet(isPresented: $weighing) { WeightView(health: store.snapshot?.health) }
            .sheet(isPresented: $noting) { MealNoteView() }
        }
    }

    private var intervals: some View {
        NavigationLink { IntervalSetupView() } label: { Label("Intervals", systemImage: "timer") }
    }
}

struct CaloriesRow: View {
    let eaten: Double
    let target: Double?

    var body: some View {
        HStack {
            if let target, target > 0 {
                Gauge(value: min(eaten, target), in: 0...target) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(eaten > target ? .orange : .green)
                VStack(alignment: .leading) {
                    Text("\(Int(eaten)) / \(Int(target)) cal")
                    let left = Int(target - eaten)
                    Text(left >= 0 ? "\(left) left" : "\(-left) over").font(.footnote).foregroundStyle(left >= 0 ? Color.secondary : Color.orange)
                }
            } else {
                Text("\(Int(eaten)) cal eaten")
            }
        }
    }
}

struct PlanRow: View {
    let item: Snapshot.Health.PlanItem
    @Environment(WatchStore.self) private var store

    var body: some View {
        let done = item.done == true || store.isPlanDone(item.id)
        Button {
            guard !done else { return }
            store.enqueue(.planDone(itemID: item.id, title: item.activity, date: ISO8601.localDay()))
        } label: {
            HStack {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading) {
                    Text(item.activity).strikethrough(done)
                    if let detail = item.detail, !detail.isEmpty { Text(detail).font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
        .disabled(done)
    }
}

/// Weight by Digital Crown in 0.1 steps, starting at the last weigh-in.
struct WeightView: View {
    let health: Snapshot.Health?
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double = 0

    private var pounds: Bool { health?.usesPounds ?? true }
    private var unit: String { pounds ? "lb" : "kg" }

    var body: some View {
        VStack(spacing: 6) {
            Text(value.formatted(.number.precision(.fractionLength(1))) + " " + unit)
                .font(.title2.monospacedDigit())
                .focusable()
                .digitalCrownRotation($value, from: pounds ? 80 : 36, through: pounds ? 500 : 227, by: 0.1, sensitivity: .low)
            Text("Turn the Crown").font(.caption2).foregroundStyle(.secondary)
            Button("Send") {
                store.enqueue(.weight(value: (value * 10).rounded() / 10, unit: unit, date: ISO8601.localDay()))
                dismiss()
            }
        }
        .onAppear {
            let kg = health?.weight?.kg ?? (pounds ? 200 / 2.20462 : 90)
            value = ((pounds ? kg * 2.20462 : kg) * 10).rounded() / 10
        }
    }
}

struct MealNoteView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                TextField("What did you eat?", text: $text)
                Button("Send") {
                    store.enqueue(.mealNote(text: text.trimmingCharacters(in: .whitespacesAndNewlines), date: ISO8601.localDay()))
                    dismiss()
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

struct RecentMealsView: View {
    let meals: [Snapshot.Health.RecentMeal]
    @Environment(WatchStore.self) private var store
    @State private var sent: Set<String> = []

    var body: some View {
        List(meals) { meal in
            Button {
                store.enqueue(.recentMeal(key: meal.key, name: meal.name, calories: meal.calories, date: ISO8601.localDay()))
                sent.insert(meal.key)
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(meal.name)
                        if let cal = meal.calories { Text("\(Int(cal)) cal").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if sent.contains(meal.key) { Image(systemName: "clock") }
                }
            }
        }
        .navigationTitle("Recent")
    }
}

// MARK: - More: queue and settings

struct MoreView: View {
    @Environment(WatchStore.self) private var store
    @State private var confirmUnpair = false
    @AppStorage("opensOnClock") private var opensOnClock = true

    var body: some View {
        NavigationStack {
            List {
                Section("On the way") {
                    if store.queue.isEmpty {
                        Text("Nothing waiting").foregroundStyle(.secondary)
                    }
                    ForEach(store.queue) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.change.summary).lineLimit(2)
                            Text(item.applied == true ? "saved" : item.isSent ? (item.change.waitsForPhone ? "sent · confirm on your phone" : "sent · waiting for your phone") : (item.lastError ?? "queued"))
                                .font(.caption2).foregroundStyle(.secondary)
                            if item.applied != true {
                                Button("Cancel", role: .destructive) { Task { await store.cancel(item.cid) } }
                                    .font(.caption)
                            }
                        }
                    }
                }
                Section {
                    Toggle("Open on the clock", isOn: $opensOnClock)
                }
                Section {
                    Button("Refresh") { Task { await store.refresh() } }
                    LabeledContent("Server", value: store.server.label)
                    Button("Unpair", role: .destructive) { confirmUnpair = true }
                } footer: {
                    Text("Unpairing forgets this watch's key. Revoke it on the work page too.")
                }
                Section("Testing") {
                    Button(store.server == .staging ? "Use Kel Engage" : "Use staging") {
                        store.switchServer(to: store.server == .staging ? .production : .staging)
                    }
                }
            }
            .navigationTitle("More")
            .confirmationDialog("Unpair this watch?", isPresented: $confirmUnpair) {
                Button("Unpair", role: .destructive) { store.unpair() }
            }
        }
    }
}
