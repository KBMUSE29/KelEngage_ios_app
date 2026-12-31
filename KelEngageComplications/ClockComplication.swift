import SwiftUI
import WidgetKit

/// Opens Kel Engage on the dwarven clock, from any watch face. A still picture: watchOS doesn't animate complications, and hands
/// that don't move would read as the wrong time, so it shows crossed swords over a gear.
struct ClockComplication: Widget {
    /// The watch app's `FaceLink.clock` (ContentView.swift); keep the two in step.
    static let url = URL(string: "kelengage-watch://clock")!

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KelEngageClock", provider: ClockProvider()) { _ in
            ClockComplicationView()
                .widgetURL(Self.url)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Dwarven Clock")
        .description("Opens Engage on the dwarven clock.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct ClockEntry: TimelineEntry { let date: Date }

/// Nothing on it changes, so one entry lasts for good.
struct ClockProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClockEntry { ClockEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ClockEntry) -> Void) { completion(ClockEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ClockEntry>) -> Void) {
        completion(Timeline(entries: [ClockEntry(date: .now)], policy: .never))
    }
}

struct ClockComplicationView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Dwarven Clock", systemImage: "gearshape.fill")
        case .accessoryRectangular:
            HStack(spacing: 8) {
                emblem.aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Dwarven Clock").font(.headline).minimumScaleFactor(0.8).lineLimit(2)
                    Text("Engage").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Dwarven Clock")
        case .accessoryCorner:
            emblem.widgetLabel("Engage").accessibilityLabel("Dwarven Clock")
        default:
            emblem.accessibilityLabel("Dwarven Clock")
        }
    }

    private var emblem: some View { ClockEmblem(flat: mode != .fullColor).widgetAccentable() }
}

/// Opens straight on the interval timer, past the clock (Kel, 2026-12-31).
struct IntervalsComplication: Widget {
    /// The watch app's `FaceLink.intervals` (ContentView.swift); keep the two in step.
    static let url = URL(string: "kelengage-watch://intervals")!

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KelEngageIntervals", provider: ClockProvider()) { _ in
            IntervalsComplicationView()
                .widgetURL(Self.url)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Intervals")
        .description("Opens Engage on the interval timer.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct IntervalsComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline: Label("Intervals", systemImage: "timer")
        case .accessoryRectangular: Label("Intervals", systemImage: "timer").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner: Image(systemName: "timer").font(.title2).widgetAccentable().widgetLabel("Intervals").accessibilityLabel("Intervals")
        default:
            Image(systemName: "timer").font(.title2).widgetAccentable()
                .frame(maxWidth: .infinity, maxHeight: .infinity).background { AccessoryWidgetBackground() }.clipShape(.circle).accessibilityLabel("Intervals")
        }
    }
}
