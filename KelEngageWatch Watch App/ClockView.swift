import SceneKit
import SwiftUI
import WatchKit

/// What the clock's corner wheels say, one for each page of the app: from the snapshot without what was checked off here but
/// isn't on the phone yet, and from what this watch still has to send.
struct ClockReadings: Equatable {
    var caloriesLeft: Int?
    var caloriesEaten: Int?
    /// Share of today's calories still left, 0 to 1: how far the mainspring is wound.
    var energy = 0.0
    var trainingLeft = 0
    var todos = 0
    /// Waiting items past their follow-up day, and tasks past their due day.
    var overdue = 0
    /// Open next actions in all the projects.
    var actions = 0
    var unsent = 0
    var hasData = false

    init(snapshot: Snapshot?, unsent: Int = 0, today: String = ISO8601.localDay(), isCheckedOff: (String) -> Bool, isPlanDone: (String) -> Bool) {
        self.unsent = unsent
        guard let snapshot else { return }
        hasData = true
        caloriesEaten = snapshot.health?.calories?.eaten.map { Int($0.rounded()) }
        if let eaten = snapshot.health?.calories?.eaten, let target = snapshot.health?.calories?.target, target > 0 {
            caloriesLeft = Int((target - eaten).rounded())
            energy = min(max((target - eaten) / target, 0), 1)
        }
        trainingLeft = (snapshot.health?.plan ?? []).filter { $0.done != true && !isPlanDone($0.id) }.count
        todos = snapshot.todos.filter { !isCheckedOff($0.id) }.count
        actions = snapshot.groups.flatMap(\.items).filter { !isCheckedOff($0.id) }.count
        overdue = (snapshot.waiting?.filter { $0.overdue == true }.count ?? 0) + (snapshot.due_soon?.filter { $0.due < today && !isCheckedOff($0.id) }.count ?? 0)
    }
}

/// The dwarven clock: a 3D movement behind sword hands (GearClock), with a piece in each corner for a page. An app screen, not a
/// watch face (Apple allows no custom ones). This is only the glass: the numbers and the buttons. Pressing a corner opens the page
/// it's about, or a meal note; the heart and the balance wheel open More. The movement is `ClockWorks`, behind all the pages.
struct ClockView: View {
    let readings: ClockReadings
    /// Added to the time, for pictures at a set hour.
    var shift: TimeInterval = 0
    /// Shows the Always On look, for pictures.
    var dim = false
    /// The latest heart rate, or nil when there's none from the last half hour.
    var bpm: Double?
    let noteMeal: () -> Void
    let open: (WatchPage) -> Void
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    private var wristDown: Bool { luminanceReduced || dim }

    var body: some View {
        GeometryReader { geo in
            marks.frame(width: Movement.size.width, height: Movement.size.height).scaleEffect(Movement.scale(in: geo.size))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        // The system time would cover a corner. Hiding the toolbar alone leaves it there (watchOS 27.2), and this is the only call that works.
        ._statusBarHidden()
    }

    /// The numbers and the buttons, on the glass.
    private var marks: some View {
        let r = readings
        return ZStack {
            Button { open(.more) } label: { Color.clear.frame(width: 52, height: 40).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel("More. " + (r.unsent > 0 ? "\(r.unsent) on the way" : "Everything is sent"))
                .position(x: Movement.middle.x, y: Movement.middle.y - 1)
            // The balance wheel opens More too.
            Button { open(.more) } label: { Color.clear.frame(width: 38, height: 38).contentShape(Circle()) }
                .buttonStyle(.plain).accessibilityHidden(true)
                .position(x: Movement.middle.x + Double(GearClock.balance.x), y: Movement.middle.y - Double(GearClock.balance.y))
            corner(0, r.hasData ? "\(r.todos)" : "–", "checklist", .now, "Now. \(r.todos) to-dos left" + (r.overdue > 0 ? ", \(r.overdue) overdue" : ""), alert: r.overdue > 0)
            corner(1, r.hasData ? "\(r.actions)" : "–", "hammer.fill", .projects, "Projects. \(r.actions) next actions")
            // The runner replaces the flame while there's training to do.
            corner(2, r.caloriesLeft.map { $0 >= 0 ? "\($0)" : "+\(-$0)" } ?? "–", r.trainingLeft > 0 ? "figure.run" : "flame.fill", .health,
                   "Health. " + (r.caloriesLeft.map { $0 >= 0 ? "\($0) calories left" : "\(-$0) calories over" } ?? "No calories yet") + (r.trainingLeft > 0 ? ", training to do" : ""), alert: (r.caloriesLeft ?? 0) < 0)
            corner(3, r.caloriesEaten.map { "\($0)" } ?? "–", "fork.knife", nil, "Meal note. " + (r.caloriesEaten.map { "\($0) calories eaten" } ?? "No calories yet"))
            TimelineView(.everyMinute) { line in
                Text((line.date + shift).formatted(.dateTime.weekday(.abbreviated).day()).uppercased()).modifier(Plaque(size: 11))
                    .accessibilityLabel(Text(line.date + shift, format: .dateTime.weekday(.wide).day().hour().minute()))
            }
            .position(x: 92, y: 13)
            if let bpm {
                HStack(spacing: 2) { Image(systemName: "heart.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(Forge.red); Text("\(Int(bpm.rounded()))") }
                    .modifier(Plaque(size: 12))
                    .accessibilityElement().accessibilityLabel("Heart rate \(Int(bpm.rounded()))")
                    .position(x: 92, y: 211)
            }
        }
        .opacity(wristDown ? 0.65 : 1)
    }

    private func corner(_ i: Int, _ text: String, _ icon: String, _ page: WatchPage?, _ label: String, alert: Bool = false) -> some View {
        let at = Movement.corners[i].center
        return Button { if let page { open(page) } else { noteMeal() } } label: {
            HStack(spacing: 2) { Image(systemName: icon).font(.system(size: 7.5, weight: .bold)); Text(text) }
                .modifier(Plaque(size: 12, color: alert ? Color(red: 1, green: 0.55, blue: 0.45) : Forge.pale))
                .frame(width: 60, height: 60, alignment: .bottom).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .position(x: at.x, y: at.y - 3)
    }
}

/// The clock's movement, behind every page and seen only on the clock's. A picture with the same hands stands in until the first
/// frame, and while the wrist is down. It stays there for good because the first frame takes a Series 5 about 10 seconds: a 3D view
/// that leaves the screen before that holds up the whole app until the frame is done (a page turned took 10 seconds).
struct ClockWorks: View {
    let readings: ClockReadings
    var shift: TimeInterval = 0
    var dim = false
    var bpm: Double?
    /// The clock is the page on screen. Nothing is built before it first is.
    let isShowing: Bool
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = GearClock.kept
    @State private var isDrawn = GearClock.kept?.isDrawn ?? false
    private var wristDown: Bool { luminanceReduced || dim }
    private var rests: Bool { wristDown || !isShowing || scenePhase == .background }

    var body: some View {
        GeometryReader { geo in
            let scale = Movement.scale(in: geo.size)
            ZStack {
                if let clock {
                    // Not told to rest before its first frame: that would wait for it too.
                    MovementView(clock: clock, rests: isDrawn && rests).equatable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                if wristDown || !isDrawn { still(geo.size, scale).transition(.opacity) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: input(geo.size), initial: true) { _, now in clock?.input = now }
            .onChange(of: clock == nil) { clock?.input = input(geo.size) }
        }
        .background(.black)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .opacity(isShowing ? 1 : 0)
        .onChange(of: rests) { _, now in clock?.rests = now }
        .task(id: isShowing || clock != nil) {
            guard isShowing || clock != nil else { return }
            #if DEBUG
            GearPictures.export()
            #endif
            let from = Date.now, made = await GearClock.load(calm: reduceMotion)
            clock = made
            made.rests = rests
            while !made.isDrawn {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            if !isDrawn { GearClock.opened = GearClock.opened ?? Date.now.timeIntervalSince(from) }
            withAnimation(.easeOut(duration: 0.5)) { isDrawn = true }
        }
    }

    private func input(_ size: CGSize) -> GearClock.Input { GearClock.Input(size: size, bpm: bpm, shift: shift, energy: readings.hasData ? readings.energy : 0.5, overdue: readings.overdue > 0, crownOnLeft: WKInterfaceDevice.current().crownOrientation == .left) }

    /// A picture of the movement, straight on, with hands that tell the time.
    private func still(_ size: CGSize, _ scale: Double) -> some View {
        ZStack {
            Color.black
            Image("Gears/poster").resizable().frame(width: size.width, height: size.width * 224 / 184).opacity(wristDown ? 0.5 : 1)
            TimelineView(.everyMinute) { line in
                let hands = Movement.hands(line.date + shift)
                ZStack {
                    Image("Gears/hour").resizable().frame(width: 100, height: 100).rotationEffect(.radians(hands.hour))
                    Image("Gears/minute").resizable().frame(width: 140, height: 140).rotationEffect(.radians(hands.minute))
                }
                .scaleEffect(scale).opacity(wristDown ? 0.8 : 1)
            }
        }
    }
}

/// Updated only when it starts or stops, so nothing else on the screen reaches the 3D view.
private struct MovementView: View, Equatable {
    let clock: GearClock
    let rests: Bool

    nonisolated static func == (a: Self, b: Self) -> Bool { a.clock === b.clock && a.rests == b.rests }

    var body: some View {
        SceneView(scene: clock.scene, pointOfView: clock.camera, options: rests ? [] : [.rendersContinuously], preferredFramesPerSecond: rests ? 1 : 30, antialiasingMode: .multisampling2X, delegate: clock)
    }
}

/// Small words over the movement, on dark metal so they can be read.
private struct Plaque: ViewModifier {
    let size: Double
    var color = Forge.pale

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .heavy, design: .serif)).foregroundStyle(color).lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 0.5)
            .background(Capsule().fill(.black.opacity(0.62)).stroke(Forge.brass.opacity(0.55), lineWidth: 0.6))
    }
}

#if DEBUG
/// For looking at the clock without pairing: launch with `-clockDemo` (made-up numbers in the real pages). `-clockExport` also
/// saves its parts as pictures for Kel Engage Studio (DesignStudio/README.md).
enum ClockDemo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-clockDemo")
    /// `-clockDim`: how it looks with the wrist down.
    static let isDim = ProcessInfo.processInfo.arguments.contains("-clockDim")

    /// `-clockBPM 72`: a made-up heart rate.
    static let bpm: Double? = { let b = UserDefaults.standard.double(forKey: "clockBPM"); return b > 0 ? b : nil }()

    @MainActor static func export() {
        guard ProcessInfo.processInfo.arguments.contains("-clockExport") else { return }
        for part in ClockParts.shared.all.values {
            try? UIImage(cgImage: part.image).pngData()?.write(to: URL.documentsDirectory.appending(path: "\(part.name).png"))
        }
    }

    /// `-clockAt 10:09` starts the clock at that time.
    static let shift: TimeInterval = {
        guard let parts = UserDefaults.standard.string(forKey: "clockAt")?.split(separator: ":").compactMap({ Int($0) }), parts.count == 2,
              let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 24, of: .now) else { return 0 }
        return date.timeIntervalSinceNow
    }()

    static let example = {
        var r = ClockReadings(snapshot: nil, isCheckedOff: { _ in false }, isPlanDone: { _ in false })
        r.hasData = true; r.caloriesLeft = 760; r.caloriesEaten = 1240; r.energy = 0.38; r.trainingLeft = 1; r.todos = 3; r.overdue = 1; r.actions = 7; r.unsent = 2
        return r
    }()
}
#endif
