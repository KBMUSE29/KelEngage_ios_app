import SwiftUI

/// How a checked-off to-do leaves its list (Kel, 2026-12-26): crossed out for a second, then one of these at random,
/// never the same one twice in a row.
enum CheckOffExit: String, CaseIterable {
    case toss, fall, shred, burst, evaporate

    static func next(after last: CheckOffExit?) -> CheckOffExit {
        allCases.filter { $0 != last }.randomElement() ?? .toss
    }

    private static let key = "lastCheckOffExit"
    /// The next one, remembered so it isn't repeated, on another screen or after a restart either.
    static func pick(_ defaults: UserDefaults = .standard) -> CheckOffExit {
        let exit = next(after: defaults.string(forKey: key).flatMap(CheckOffExit.init))
        defaults.set(exit.rawValue, forKey: key)
        return exit
    }
}

let checkOffExitSeconds = 0.8

/// The checked-off rows a list still shows. The save goes out at the tap as before; this only keeps the row on screen.
/// A row leaves once the list itself has dropped it, so one that couldn't be saved is never shown leaving.
@Observable
final class LeavingRows<Item: Identifiable> where Item.ID == String {
    struct Leaving { let item: Item, index: Int, exit: CheckOffExit; var isExiting = false }
    private(set) var rows: [String: Leaving] = [:]
    @ObservationIgnored private var listed: [Item] = []
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private let giveUp: Duration

    /// Where each row is on the screen.
    @ObservationIgnored var frames: [String: CGRect] = [:]

    init(pause: Duration = .seconds(1), giveUp: Duration = .seconds(8)) {
        self.pause = pause
        self.giveUp = giveUp
    }

    /// The list with the leaving rows where they were.
    func with(_ items: [Item]) -> [Item] {
        var all = items
        let here = Set(items.map(\.id))
        for row in rows.values.filter({ !here.contains($0.item.id) }).sorted(by: { $0.index < $1.index }) {
            all.insert(row.item, at: min(row.index, all.count))
        }
        return all
    }

    /// What the list itself holds now.
    func update(_ items: [Item]) { listed = items }

    func checkedOff(_ id: String) {
        guard rows[id] == nil, let index = with(listed).firstIndex(where: { $0.id == id }) else { return }
        rows[id] = Leaving(item: with(listed)[index], index: index, exit: .pick())
        Task {
            try? await Task.sleep(for: pause)
            let end = ContinuousClock.now + giveUp
            while listed.contains(where: { $0.id == id }), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(100)) }
            if !listed.contains(where: { $0.id == id }) {
                rows[id]?.isExiting = true
                try? await Task.sleep(for: .seconds(checkOffExitSeconds))
            }
            withAnimation { _ = rows.removeValue(forKey: id) }
        }
    }
}

extension EnvironmentValues {
    /// Called with a to-do's id when its circle or swipe checks it off.
    @Entry var checkedOff: ((String) -> Void)? = nil
    /// This row was just checked off and is on its way out.
    @Entry var isCrossedOut = false
}

/// The layer above a list where leaving rows are drawn: a list clips its rows, so nothing could fly out of one.
@Observable
final class ExitStage {
    struct Act: Identifiable {
        let id = UUID()
        let row: AnyView, frame: CGRect, exit: CheckOffExit
    }
    private(set) var acts: [Act] = []

    func play(_ row: AnyView, frame: CGRect, exit: CheckOffExit) {
        let act = Act(row: row, frame: frame, exit: exit)
        acts.append(act)
        Task {
            try? await Task.sleep(for: .seconds(checkOffExitSeconds + 0.1))
            acts.removeAll { $0.id == act.id }
        }
    }
}

private struct ExitStageModifier: ViewModifier {
    @State private var stage = ExitStage()

    func body(content: Content) -> some View {
        content
            .environment(stage)
            .overlay {
                GeometryReader { geo in
                    let origin = geo.frame(in: .global).origin
                    ForEach(stage.acts) { act in
                        ExitActView(act: act)
                            .frame(width: act.frame.width, height: act.frame.height)
                            .offset(x: act.frame.minX - origin.x, y: act.frame.minY - origin.y)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

private struct ExitActView: View {
    let act: ExitStage.Act
    @State private var progress = 0.0

    var body: some View {
        act.row
            .modifier(ExitEffect(exit: act.exit, progress: progress))
            .onAppear { withAnimation(.easeIn(duration: checkOffExitSeconds)) { progress = 1 } }
    }
}

extension View {
    /// Put around a list that uses `LeavingForEach`.
    func exitStage() -> some View { modifier(ExitStageModifier()) }
}

/// A list's rows, with checked-off ones crossed out and then leaving.
struct LeavingForEach<Item: Identifiable, Row: View>: View where Item.ID == String {
    let items: [Item]
    /// Rows can be dragged when this is set.
    var move: ((ListMove) -> Void)? = nil
    @ViewBuilder let row: (Item) -> Row
    @Environment(ExitStage.self) private var stage: ExitStage?
    @State private var leaving = LeavingRows<Item>()

    var body: some View {
        ForEach(leaving.with(items)) { item in
            let state = leaving.rows[item.id]
            row(item)
                .environment(\.isCrossedOut, state != nil)
                .environment(\.checkedOff) { leaving.checkedOff($0) }
                .opacity(state?.isExiting == true ? 0 : 1)   // the stage draws it from here on
                .allowsHitTesting(state == nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { leaving.frames[item.id] = $0 }
                .onChange(of: state?.isExiting == true) { _, exiting in
                    guard exiting, let state, let frame = leaving.frames[item.id] else { return }
                    stage?.play(AnyView(row(item).environment(\.isCrossedOut, true)), frame: frame, exit: state.exit)
                }
        }
        .draggable(leaving.with(items).map(\.id), move: move)
        .onChange(of: items.map(\.id), initial: true) { leaving.update(items) }
    }
}

struct ExitEffect: ViewModifier, Animatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let exit: CheckOffExit?
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        if let exit, progress > 0 {
            if reduceMotion { content.opacity(1 - progress) } else { effect(exit, content) }
        } else {
            content
        }
    }

    @ViewBuilder private func effect(_ exit: CheckOffExit, _ content: Content) -> some View {
        let p = progress
        switch exit {
        case .toss:   // flicked off to the right, spinning
            content
                .rotationEffect(.degrees(24 * p), anchor: .bottomLeading)
                .offset(x: 520 * p, y: -70 * sin(p * .pi))
        case .fall:   // comes off its hook at one end, swings and drops
            content
                .rotationEffect(.degrees(p < 0.55 ? 26 * sin(p / 0.55 * .pi * 0.75) : 18 + 50 * (p - 0.55)), anchor: .topLeading)
                .offset(y: p < 0.55 ? 0 : 420 * pow(p - 0.55, 2) * 4)
                .opacity(p < 0.7 ? 1 : (1 - p) / 0.3)
        case .shred:   // cut into strips that pull apart
            ZStack {
                ForEach(0..<6, id: \.self) { i in
                    content
                        .mask { GeometryReader { g in Rectangle().frame(height: g.size.height / 6 + 0.5).offset(y: g.size.height / 6 * Double(i)) } }
                        .offset(x: (i.isMultiple(of: 2) ? 1 : -1) * 420 * p * p)
                }
            }
            .opacity(1 - p * p)
        case .burst:   // pops into confetti
            content
                .scaleEffect(1 + 0.12 * p).opacity(max(0, 1 - 3 * p))
                .overlay { Confetti(progress: p) }
        case .evaporate:   // drifts up as mist
            content
                .scaleEffect(x: 1 + 0.15 * p, y: 1 + 0.5 * p, anchor: .bottom)
                .blur(radius: 14 * p).offset(y: -34 * p).opacity(1 - p)
        }
    }
}

private struct Confetti: View {
    let progress: Double
    private static let colors: [Color] = [.pink, .orange, .yellow, .green, .blue, .purple]

    var body: some View {
        Canvas { context, size in
            let origin = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<72 {
                // Spread by the golden angle: even, and the same in every frame.
                let angle = Double(i) * 2.39996, reach = 0.35 + 0.65 * Double((i * 37) % 48) / 48
                let x = origin.x + (Double((i * 29) % 48) / 48 - 0.5) * (size.width - 180) + cos(angle) * reach * 110 * progress
                let y = origin.y + sin(angle) * reach * 90 * progress + 60 * progress * progress
                var c = context
                c.opacity = 1 - progress * progress
                c.translateBy(x: x, y: y)
                c.rotate(by: .degrees(Double(i * 40) + 420 * progress))
                c.fill(Path(CGRect(x: -4, y: -2.5, width: 8, height: 5)), with: .color(Self.colors[i % Self.colors.count]))
            }
        }
        .padding(-90)   // room to fly past the row
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
