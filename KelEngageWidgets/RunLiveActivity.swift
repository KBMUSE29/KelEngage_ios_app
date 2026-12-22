import ActivityKit
import SwiftUI
import WidgetKit

/// The run guide while the phone is locked: distance left, time, the next turn, and Off route.
struct RunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            RunLockScreenView(context: context)
                .padding()
                .activityBackgroundTint(context.state.offRoute ? Color.red.opacity(0.25) : nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading) {
                        Text("Left").font(.caption2).foregroundStyle(.secondary)
                        Text(RunActivityFormat.miles(context.state.left)).font(.title3.bold().monospacedDigit())
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        Text("Time").font(.caption2).foregroundStyle(.secondary)
                        RunClock(state: context.state).font(.title3.bold().monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 90, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RunStatusLine(state: context.state, name: context.attributes.routeName)
                }
            } compactLeading: {
                Image(systemName: context.state.offRoute ? "exclamationmark.triangle.fill" : "figure.run")
                    .foregroundStyle(context.state.offRoute ? .red : .green)
            } compactTrailing: {
                Text(RunActivityFormat.miles(context.state.left)).monospacedDigit()
            } minimal: {
                Image(systemName: context.state.offRoute ? "exclamationmark.triangle.fill" : "figure.run")
                    .foregroundStyle(context.state.offRoute ? .red : .green)
            }
        }
    }
}

struct RunLockScreenView: View {
    let context: ActivityViewContext<RunActivityAttributes>

    var body: some View {
        let state = context.state
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(context.attributes.routeName, systemImage: "figure.run").font(.headline).lineLimit(1)
                Spacer()
                // A live timer takes all the width it can; a fixed frame keeps it on the right.
                RunClock(state: state).font(.headline.monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 80, alignment: .trailing)
            }
            ProgressView(value: min(state.done, context.attributes.total), total: max(context.attributes.total, 1))
                .tint(state.offRoute ? .red : .green)
            HStack {
                Text("\(RunActivityFormat.miles(state.done)) done").monospacedDigit()
                Spacer()
                Text("\(RunActivityFormat.miles(state.left)) left").monospacedDigit().bold()
            }
            .font(.subheadline)
            RunStatusLine(state: state, name: nil)
        }
    }
}

struct RunClock: View {
    let state: RunActivityAttributes.ContentState

    var body: some View {
        if let start = state.clockStart, !state.finished {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
        } else {
            Text(RunActivityFormat.clock(state.elapsed))
        }
    }
}

struct RunStatusLine: View {
    let state: RunActivityAttributes.ContentState
    let name: String?

    var body: some View {
        if state.finished {
            Label("Route complete", systemImage: "flag.checkered").foregroundStyle(.green).font(.subheadline.bold())
        } else if state.offRoute {
            Label(state.hint ?? "Off route", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.subheadline.bold())
        } else if state.clockStart == nil {
            Label("Paused", systemImage: "pause.fill").font(.subheadline)
        } else if let turn = state.nextTurn {
            Label(turn, systemImage: turn.hasPrefix("U-turn") ? "arrow.uturn.down" : turn.contains("left") ? "arrow.turn.up.left" : "arrow.turn.up.right").font(.subheadline)
        } else if let name {
            Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

#Preview("Lock Screen", as: .content, using: RunActivityAttributes(routeName: "Arizona loop", total: 8047)) {
    RunLiveActivity()
} contentStates: {
    RunActivityAttributes.ContentState(done: 3200, left: 4847, clockStart: .now.addingTimeInterval(-1260), elapsed: 1260, offRoute: false, nextTurn: "Turn left · 30 m", finished: false)
    RunActivityAttributes.ContentState(done: 3300, left: 4747, clockStart: .now.addingTimeInterval(-1300), elapsed: 1300, offRoute: true, hint: "The route is 40 m to your left.", finished: false)
}
