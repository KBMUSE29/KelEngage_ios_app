import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The focus timer while the phone is locked: what Kel is doing, the time left, Done and 5 More Min.
struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            FocusLockScreenView(title: context.attributes.title, state: context.state, isOver: context.isStale).padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("Focus", systemImage: "timer").font(.caption).foregroundStyle(.tint) }
                DynamicIslandExpandedRegion(.trailing) { FocusClock(state: context.state, isOver: context.isStale).font(.title3.bold().monospacedDigit()) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        Text(context.attributes.title).lineLimit(1)
                        FocusButtons()
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(.tint)
            } compactTrailing: {
                FocusClock(state: context.state, isOver: context.isStale).frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(.tint)
            }
        }
    }
}

struct FocusLockScreenView: View {
    let title: String, state: FocusActivityAttributes.ContentState, isOver: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: "timer").font(.headline).lineLimit(1)
                Spacer()
                FocusClock(state: state, isOver: isOver).font(.title3.bold().monospacedDigit())
            }
            ProgressView(timerInterval: state.start...max(state.end, state.start.addingTimeInterval(1)), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            FocusButtons()
        }
    }
}

private struct FocusClock: View {
    let state: FocusActivityAttributes.ContentState, isOver: Bool
    var body: some View {
        if isOver { Text("Time’s up") } else {
            // A live timer takes all the width it can; a fixed frame keeps it on the right.
            Text(timerInterval: state.start...max(state.end, state.start.addingTimeInterval(1)), countsDown: true).monospacedDigit().multilineTextAlignment(.trailing).frame(width: 80, alignment: .trailing)
        }
    }
}

private struct FocusButtons: View {
    var body: some View {
        HStack {
            Button(intent: FocusDoneIntent()) { Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity) }.tint(.green)
            Button(intent: FocusMoreIntent()) { Label("5 More Min", systemImage: "plus").frame(maxWidth: .infinity) }
        }
        .font(.subheadline.bold())
        .buttonStyle(.bordered)
    }
}
