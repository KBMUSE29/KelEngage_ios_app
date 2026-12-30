import SwiftUI

struct HistoryData: Decodable {
    struct Item: Decodable, Identifiable { let id: String, text: String, ts: String, change: Bool }
    struct Event: Decodable, Identifiable { let id: String, title: String, time: String }
    struct Day: Decodable, Identifiable { let day: String, done: [Item], events: [Event]; var id: String { day } }
    let week: Int, last_week: Int, month: Int, streak: Int, best: Int, days: [Day]
}

/// What Kel finished, day by day, with a search across all of it (Engage web's History).
struct HistoryView: View {
    @State private var model = DerivedModel<HistoryData>("history")
    @State private var search = ""
    @State private var shown = 14

    var body: some View {
        StoreGate(model: model) { history in
            let days = found(history)
            List {
                if search.isEmpty {
                    Section {
                        LabeledContent("Done this week", value: "\(history.week)")
                        LabeledContent("Last week", value: "\(history.last_week)")
                        LabeledContent("Done this month", value: "\(history.month)")
                        LabeledContent("Day streak", value: history.best > history.streak ? "\(history.streak) · best \(history.best)" : "\(history.streak)")
                    }
                }
                if days.isEmpty { Text(search.isEmpty ? "Nothing finished yet." : "Nothing finished matches “\(search)”.").foregroundStyle(.secondary) }
                ForEach(days.prefix(shown)) { day in
                    Section(day.day == ISO8601.localDay() ? "Today" : DayText.short(day.day) ?? day.day) {
                        if day.done.isEmpty { Text("Nothing finished.").foregroundStyle(.secondary) }
                        ForEach(day.done) { item in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: item.change ? "pencil.circle" : "checkmark.circle.fill").foregroundStyle(item.change ? Color.secondary : .green)
                                Text(item.text)
                                Spacer(minLength: 8)
                                if let at = BriefingView.time(item.ts) { Text(at, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        ForEach(day.events) { event in LabeledContent { Text(event.time) } label: { Label(event.title, systemImage: "calendar") }.foregroundStyle(.secondary) }
                    }
                }
                if days.count > shown { Button("Show Older Days") { shown += 14 } }
                StoreFooter(saves: false)
            }
            .searchable(text: $search, prompt: "Search what you finished")
        }
        .navigationTitle("History")
        .appPage()
    }

    private func found(_ history: HistoryData) -> [HistoryData.Day] {
        guard !search.isEmpty else { return history.days }
        return history.days.compactMap { day in
            let hits = day.done.filter { $0.text.localizedStandardContains(search) }
            return hits.isEmpty ? nil : .init(day: day.day, done: hits, events: [])
        }
    }
}
