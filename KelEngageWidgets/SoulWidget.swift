import SwiftUI
import WidgetKit

/// Soul on the Home and Lock Screens (D-4, D-8): today's lesson and practice, the week, a journal prompt. Read only;
/// Write opens Kel Engage in Claude; Talk it through starts a chat in the Claude app.
struct SoulWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SoulWidgetState.widgetKind, provider: SoulProvider()) { entry in
            SoulWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Soul")
        .description("This week's lesson, today's practice and a journal prompt.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct SoulEntry: TimelineEntry {
    let date: Date
    let state: SoulWidgetState

    /// The card is from an earlier day: today's ticks aren't known.
    var isOld: Bool {
        guard let card = state.card else { return false }
        return card.today != Self.day(date)
    }

    static func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

struct SoulProvider: TimelineProvider {
    func placeholder(in context: Context) -> SoulEntry { SoulEntry(date: .now, state: .init(card: .sample)) }

    func getSnapshot(in context: Context, completion: @escaping (SoulEntry) -> Void) {
        let state = SoulWidgetState.load()
        completion(SoulEntry(date: .now, state: context.isPreview && state.card == nil ? .init(card: .sample) : state))
    }

    /// Now, and again just after midnight so yesterday's ticks show as old. The app reloads it when the card changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SoulEntry>) -> Void) {
        let state = SoulWidgetState.load()
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86400)).addingTimeInterval(60)
        completion(Timeline(entries: [SoulEntry(date: .now, state: state), SoulEntry(date: midnight, state: state)], policy: .after(midnight)))
    }
}

struct SoulWidgetView: View {
    let entry: SoulEntry
    @Environment(\.widgetFamily) private var family

    private var card: SoulCard? { entry.state.card }
    private var prompt: String { card?.prompt ?? "Write a few lines about today." }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(card?.lesson?.title ?? "Soul: \(prompt)")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(card?.lesson?.title ?? "Soul").font(.headline).widgetAccentable()
                Text(card?.lesson.map { practiceLine($0) } ?? prompt).font(.caption).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemSmall:
            small.widgetURL(SoulWidgetState.writeURL)
        default:
            medium
        }
    }

    private func practiceLine(_ lesson: SoulCard.Lesson) -> String {
        (lesson.done && !entry.isOld ? "✓ " : "") + lesson.practice
    }

    @ViewBuilder
    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Soul", systemImage: "leaf").font(.headline).foregroundStyle(.green)
            Text(entry.state.problem ?? "Open Kel Engage on this iPhone to load your lesson.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var small: some View {
        if let card {
            VStack(alignment: .leading, spacing: 4) {
                Label("Soul", systemImage: "leaf").font(.caption.bold()).foregroundStyle(.green)
                if let lesson = card.lesson {
                    Text(lesson.title).font(.headline).lineLimit(2)
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: lesson.done && !entry.isOld ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(lesson.done && !entry.isOld ? .green : .secondary)
                        Text(lesson.practice).font(.caption2).lineLimit(3)
                    }
                } else {
                    Text(prompt).font(.subheadline).lineLimit(4)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            empty
        }
    }

    @ViewBuilder
    private var medium: some View {
        if let card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(card.lesson?.title ?? "Soul", systemImage: "leaf").font(.headline).foregroundStyle(.green).lineLimit(1)
                    Spacer()
                    Text("\(card.week.practice)/7 practice · \(card.week.journal) journal").font(.caption2).foregroundStyle(.secondary)
                }
                if let lesson = card.lesson {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: lesson.done && !entry.isOld ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(lesson.done && !entry.isOld ? .green : .secondary)
                        Text(lesson.practice).font(.caption).lineLimit(2)
                    }
                }
                Text(prompt).font(.caption).italic().foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Link(destination: SoulWidgetState.writeURL) {
                        Label(card.journaled_today && !entry.isOld ? "Write more" : "Write", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity)
                    }
                    Link(destination: SoulWidgetState.talkURL) {
                        Label("Talk it through", systemImage: "bubble.left.and.bubble.right").frame(maxWidth: .infinity)
                    }
                }
                .font(.caption.bold())
                .buttonStyle(.bordered)
            }
        } else {
            empty
        }
    }
}

extension SoulCard {
    static let sample = SoulCard(
        v: 1, at: "2026-12-22T18:00:00Z", today: SoulEntry.day(.now),
        lesson: .init(title: "Pause before replying", move: "Take one breath first.", practice: "One pause before a hard reply.", prompt: "When did you rush today?", done: false),
        week: .init(practice: 2, journal: 1), prompt: "When did you rush today?", working_on: ["Patience"], journaled_today: false)
}

#Preview("Medium", as: .systemMedium) {
    SoulWidget()
} timeline: {
    SoulEntry(date: .now, state: .init(card: .sample))
    SoulEntry(date: .now, state: .init(problem: "Turn on Soul widget for this iPhone on the work page."))
}

#Preview("Small", as: .systemSmall) {
    SoulWidget()
} timeline: {
    SoulEntry(date: .now, state: .init(card: .sample))
}

#Preview("Lock Screen", as: .accessoryRectangular) {
    SoulWidget()
} timeline: {
    SoulEntry(date: .now, state: .init(card: .sample))
}
