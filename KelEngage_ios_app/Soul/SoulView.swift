import SwiftUI

/// The Soul tab (D-8): the same read-only card as the widget, plus the Working on list. Writing and the coach stay in
/// Kel Engage in Claude; the buttons open it.
struct SoulView: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.openURL) private var openURL
    @State private var state = SoulWidgetState.load()
    @State private var isRefreshing = false

    var body: some View {
        NavigationStack {
            List {
                if let card = state.card {
                    if card.today != ISO8601.localDay() {
                        Text("From \(card.today). Open Kel Engage in Claude to bring today's in.").font(.footnote).foregroundStyle(.secondary)
                    }
                    lessonSection(card)
                    Section("This Week") {
                        LabeledContent("Practice", value: "\(card.week.practice) of 7 days")
                        LabeledContent("Journal", value: "\(card.week.journal) \(card.week.journal == 1 ? "day" : "days")")
                    }
                    if !card.working_on.isEmpty {
                        Section("Working On") {
                            ForEach(card.working_on, id: \.self) { Text($0) }
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Soul", systemImage: "leaf")
                    } description: {
                        Text(state.problem ?? "Nothing has arrived yet. Pull down to check again.")
                    }
                }
                Section {
                    Button("Write in Your Journal", systemImage: "square.and.pencil") { openURL(SoulWidgetState.webApp) }
                    Button("Talk It Through", systemImage: "bubble.left.and.bubble.right") { openURL(SoulWidgetState.webApp) }
                } footer: {
                    if let at = state.fetchedAt {
                        Text("Checked \(at, format: .relative(presentation: .named)). Writing and the coach open Kel Engage in Claude; nothing you write is kept on this iPhone.")
                    }
                }
            }
            .navigationTitle("Soul")
            .refreshable { await refresh() }
            .task { await refresh() }
        }
    }

    @ViewBuilder
    private func lessonSection(_ card: SoulCard) -> some View {
        if let lesson = card.lesson {
            Section("This Week's Lesson") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lesson.title).font(.headline)
                    if let move = lesson.move { Text(move).foregroundStyle(.secondary) }
                }
                Label {
                    Text(lesson.practice)
                } icon: {
                    Image(systemName: lesson.done && card.today == ISO8601.localDay() ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(lesson.done && card.today == ISO8601.localDay() ? .green : .secondary)
                }
                .accessibilityValue(lesson.done ? "Done today" : "Not done yet")
            }
        }
        if let prompt = card.prompt {
            Section("Today's Prompt") { Text(prompt).italic() }
        }
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        #if os(iOS)
        await SoulCardSync.refresh(api: uploadStore.companion, usesDeviceToken: uploadStore.usesDeviceToken)
        #endif
        state = SoulWidgetState.load()
    }
}
