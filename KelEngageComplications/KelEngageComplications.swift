import SwiftUI
import WidgetKit

/// The summary the watch app saves after each refresh (its ComplicationSummary.swift; keep the two in step).
/// Complications never call the network: they only read this file, so they stay instant and cost no battery.
struct ComplicationSummary: Codable, Equatable {
    var caloriesEaten: Double?
    var caloriesTarget: Double?
    var nextAction: String?
    var nextProject: String?
    var todosLeft: Int
    var asOf: Date?

    static let appGroup = "group.com.lucidape.kelengage"
    static let fileName = "complication.json"

    static func load() -> ComplicationSummary? {
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let data = try? Data(contentsOf: directory.appending(path: fileName)) else { return nil }
        return try? JSONDecoder().decode(ComplicationSummary.self, from: data)
    }

    static let preview = ComplicationSummary(
        caloriesEaten: 1160, caloriesTarget: 2000, nextAction: "Measure the total length",
        nextProject: "Edging", todosLeft: 3, asOf: .now
    )

    var caloriesLeft: Int? {
        guard let eaten = caloriesEaten, let target = caloriesTarget, target > 0 else { return nil }
        return Int((target - eaten).rounded())
    }
}

struct SummaryEntry: TimelineEntry {
    let date: Date
    let summary: ComplicationSummary?
}

/// One entry from the saved file. The app reloads timelines whenever the summary changes; the 30-minute policy is
/// only a fallback so a stale face eventually re-reads the file.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry {
        SummaryEntry(date: .now, summary: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) {
        completion(SummaryEntry(date: .now, summary: context.isPreview ? .preview : ComplicationSummary.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) {
        let entry = SummaryEntry(date: .now, summary: ComplicationSummary.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SummaryEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryCorner: corner
        default: inline
        }
    }

    private var summary: ComplicationSummary? { entry.summary }

    /// Calories left as a ring; the number of to-dos when there's no calorie target.
    @ViewBuilder private var circular: some View {
        if let left = summary?.caloriesLeft, let eaten = summary?.caloriesEaten, let target = summary?.caloriesTarget {
            Gauge(value: min(eaten, target), in: 0...target) {
                Text("cal")
            } currentValueLabel: {
                Text(left >= 0 ? "\(left)" : "+\(-left)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(left >= 0 ? "\(left) calories left" : "\(-left) calories over")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("\(summary?.todosLeft ?? 0)").font(.title3.bold())
                    Text("to-do").font(.caption2)
                }
            }
            .accessibilityLabel("\(summary?.todosLeft ?? 0) to-dos")
        }
    }

    @ViewBuilder private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(summary?.nextProject ?? "Next action")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .widgetAccentable()
            Text(summary?.nextAction ?? (summary == nil ? "Open Kel Engage" : "All clear"))
                .font(.headline)
                .lineLimit(2)
            if let left = summary?.caloriesLeft {
                Text(left >= 0 ? "\(left) cal left" : "\(-left) cal over").font(.caption2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var corner: some View {
        if let left = summary?.caloriesLeft, let eaten = summary?.caloriesEaten, let target = summary?.caloriesTarget {
            Text("\(max(left, 0))")
                .widgetCurvesContent()
                .widgetLabel {
                    Gauge(value: min(eaten, target), in: 0...target) { Text("cal") }
                }
        } else {
            Text("\(summary?.todosLeft ?? 0)")
                .widgetCurvesContent()
                .widgetLabel("to-dos")
        }
    }

    private var inline: some View {
        var parts: [String] = []
        if let summary { parts.append("\(summary.todosLeft) to-do\(summary.todosLeft == 1 ? "" : "s")") }
        if let left = summary?.caloriesLeft { parts.append(left >= 0 ? "\(left) cal left" : "\(-left) cal over") }
        return Text(parts.isEmpty ? "Kel Engage" : parts.joined(separator: " · "))
    }
}

struct KelEngageComplications: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KelEngageSummary", provider: Provider()) { entry in
            ComplicationView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Kel Engage")
        .description("Calories left, your next action and to-dos.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

#Preview(as: .accessoryRectangular) {
    KelEngageComplications()
} timeline: {
    SummaryEntry(date: .now, summary: .preview)
}
