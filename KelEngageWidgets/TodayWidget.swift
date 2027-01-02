import AppIntents
import SwiftUI
import WidgetKit

/// Today on the Home Screen: what to do now and next, checked off with a tap, and buttons for a to-do and food.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TodayWidgetState.widgetKind, provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("What to do now and next. Tap a circle to check it off.")
        .supportedFamilies([.systemMedium])
    }
}

struct TodayEntry: TimelineEntry { let date: Date, state: TodayWidgetState? }

struct TodayProvider: TimelineProvider {
    static let sample = TodayWidgetState(day: SoulEntry.day(.now), items: [.init(id: "1", title: "Return library books", detail: "Due today · 20 min"), .init(id: "2", title: "Call the dentist", detail: "Past due · 10 min")], caloriesLeft: 760)
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, state: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(date: .now, state: TodayWidgetState.load() ?? (context.isPreview ? Self.sample : nil)))
    }
    /// Now, and again after midnight, when yesterday's list no longer counts. The app reloads it after every change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let state = TodayWidgetState.load(), midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86400)).addingTimeInterval(60)
        completion(Timeline(entries: [TodayEntry(date: .now, state: state), TodayEntry(date: midnight, state: state)], policy: .after(midnight)))
    }
}

struct TodayWidgetView: View {
    let entry: TodayEntry

    var body: some View {
        let state = entry.state?.day == SoulEntry.day(entry.date) ? entry.state : nil
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Now", systemImage: "sun.max").font(.caption.bold()).foregroundStyle(.tint)
                Spacer()
                if let left = state?.caloriesLeft { Text("\(abs(left).formatted()) cal \(left < 0 ? "over" : "left")").font(.caption).foregroundStyle(.secondary) }
            }
            if let state {
                if state.items.isEmpty { Text("Nothing due. Enjoy the day.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(state.items.prefix(2)) { item in
                    HStack(spacing: 8) {
                        Button(intent: CheckOffIntent(id: item.id)) { Image(systemName: "circle").font(.title3).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Check off \(item.title)")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.title).font(.subheadline).lineLimit(1)
                            if !item.detail.isEmpty { Text(item.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
            } else {
                Text("Open Kel Engage to bring in today's list.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Link(destination: TodayWidgetState.addURL) { button("To-Do", "plus") }
                Link(destination: TodayWidgetState.foodURL) { button("Food", "fork.knife") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func button(_ title: String, _ image: String) -> some View {
        Label(title, systemImage: image).font(.caption.bold()).foregroundStyle(.tint).frame(maxWidth: .infinity).padding(.vertical, 6).background(.tint.opacity(0.15), in: .capsule)
    }
}

#Preview(as: .systemMedium) { TodayWidget() } timeline: {
    TodayEntry(date: .now, state: TodayProvider.sample)
    TodayEntry(date: .now, state: nil)
}
