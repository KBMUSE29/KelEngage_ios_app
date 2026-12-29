import SwiftUI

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

/// A dwarven skeleton clock: the movement turns behind sword hands, and its four corner wheels are the complications.
/// An app screen, not a watch face (Apple allows no custom ones). Pressing a wheel opens the page it's about, or a meal note;
/// the swinging balance wheel is a button nothing marks, for More.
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / Movement.size.width, geo.size.height / Movement.size.height)
            ZStack {
                if wristDown {
                    // Always On: still and dim, once a minute.
                    TimelineView(.everyMinute) { movement($0.date + shift, still: true) }.opacity(0.55)
                } else {
                    TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1 / 20, paused: scenePhase == .background)) { movement($0.date + shift, still: reduceMotion) }
                }
                ForEach(0..<4, id: \.self) { i in
                    corner(i).position(Movement.corners[i].center)
                }
                .opacity(wristDown ? 0.6 : 1)
                Button { open(.more) } label: { Color.clear.frame(width: 44, height: 44).contentShape(Circle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More. " + (readings.unsent > 0 ? "\(readings.unsent) on the way" : "Everything is sent"))
                    .position(Movement.balance)
                TimelineView(.everyMinute) { line in
                    Text(line.date.formatted(.dateTime.weekday(.abbreviated).day()).uppercased())
                        .font(.system(size: 13, weight: .heavy, design: .serif)).foregroundStyle(Forge.hot)
                        .shadow(color: Forge.ember, radius: wristDown ? 0 : 4)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: 50)
                }
                .opacity(wristDown ? 0.6 : 1)
                .position(x: 92, y: 20)
                if let bpm {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Forge.red)
                        Text("\(Int(bpm.rounded()))").font(.system(size: 14, weight: .heavy, design: .serif)).foregroundStyle(Forge.hot)
                    }
                    .shadow(color: Forge.red, radius: wristDown ? 0 : 4)
                    .accessibilityElement().accessibilityLabel("Heart rate \(Int(bpm.rounded()))")
                    .opacity(wristDown ? 0.6 : 1)
                    .position(x: 92, y: 204)
                }
            }
            .frame(width: Movement.size.width, height: Movement.size.height)
            .scaleEffect(scale)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(.black)
        .ignoresSafeArea()
        // The system time would cover a wheel. Hiding the toolbar alone leaves it there (watchOS 27.2), and this is the only call that works.
        ._statusBarHidden()
    }

    private func movement(_ date: Date, still: Bool) -> some View {
        Canvas { g, _ in ClockFace.draw(date, still: still, bpm: bpm, in: g) }
            .frame(width: Movement.size.width, height: Movement.size.height)
            .accessibilityElement()
            .accessibilityLabel(Text(date, style: .time))
    }

    @ViewBuilder private func corner(_ i: Int) -> some View {
        let r = readings
        switch i {
        case 0:
            wheel(r.hasData ? "\(r.todos)" : "–", "checklist", .gems(r.todos, of: 12), .now,
                  "Now. \(r.todos) to-dos left" + (r.overdue > 0 ? ", \(r.overdue) overdue" : ""), alert: r.overdue > 0)
        case 1:
            wheel(r.hasData ? "\(r.actions)" : "–", "hammer.fill", .gems(r.actions, of: 12), .projects, "Projects. \(r.actions) next actions")
        case 2:
            // The runner replaces the flame while there's training to do.
            wheel(r.caloriesLeft.map { $0 >= 0 ? "\($0)" : "+\(-$0)" } ?? "–", r.trainingLeft > 0 ? "figure.run" : "flame.fill", .arc(r.energy), .health,
                  "Health. " + (r.caloriesLeft.map { $0 >= 0 ? "\($0) calories left" : "\(-$0) calories over" } ?? "No calories yet") + (r.trainingLeft > 0 ? ", training to do" : ""),
                  alert: (r.caloriesLeft ?? 0) < 0)
        default:
            wheel(r.caloriesEaten.map { "\($0)" } ?? "–", "fork.knife", .arc(r.caloriesLeft == nil ? 0 : 1 - r.energy), nil,
                  "Meal note. " + (r.caloriesEaten.map { "\($0) calories eaten" } ?? "No calories yet"))
        }
    }

    private func wheel(_ text: String, _ icon: String, _ gauge: CornerDial.Gauge, _ page: WatchPage?, _ label: String, alert: Bool = false) -> some View {
        Button { if let page { open(page) } else { noteMeal() } } label: { CornerDial(text: text, icon: icon, gauge: gauge, alert: alert, glows: !wristDown).frame(width: 56, height: 56).contentShape(Circle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The still middle of a corner wheel: a number, with fire around it for how much.
struct CornerDial: View {
    enum Gauge { case arc(Double), gems(Int, of: Int) }
    let text: String
    let icon: String
    let gauge: Gauge
    var alert = false
    var glows = true

    var body: some View {
        let color = alert ? Forge.red : Forge.ember
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(red: 0.17, green: 0.1, blue: 0.06), .black], center: .center, startRadius: 2, endRadius: 20)).frame(width: 40, height: 40)
            Circle().stroke(Forge.brass, lineWidth: 1).frame(width: 39, height: 39)
            Canvas { g, size in
                g.translateBy(x: size.width / 2, y: size.height / 2)
                switch gauge {
                case .arc(let share):
                    let whole = Path { $0.addArc(center: .zero, radius: 16.6, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false) }
                    g.stroke(whole, with: .color(Forge.bronze.opacity(0.6)), lineWidth: 2.6)
                    if share > 0 { fire(whole.trimmedPath(from: 0, to: share), color, 2.6, g) }
                case .gems(let lit, let total):
                    for i in 0..<total {
                        let a = Double(i) / Double(total) * 2 * .pi, dot = Forge.circle(total > 6 ? 1.6 : 2.1, at: CGPoint(x: 16.4 * sin(a), y: -16.4 * cos(a)))
                        if i < lit { fire(dot, color, nil, g) } else { g.fill(dot, with: .color(Forge.bronze.opacity(0.7))) }
                    }
                }
            }
            .frame(width: 46, height: 46)
            VStack(spacing: -1) {
                Image(systemName: icon).font(.system(size: 7.5, weight: .bold)).foregroundStyle(Forge.pale.opacity(0.8))
                Text(text).font(.system(size: 14, weight: .heavy, design: .serif)).foregroundStyle(alert ? Color(red: 1, green: 0.6, blue: 0.5) : Forge.pale)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(width: 27)
            }
            .offset(y: -1)
        }
    }

    private func fire(_ path: Path, _ color: Color, _ width: Double?, _ g: GraphicsContext) {
        func paint(_ c: GraphicsContext, _ shade: Color, _ scale: Double) {
            if let width { c.stroke(path, with: .color(shade), style: StrokeStyle(lineWidth: width * scale, lineCap: .round)) } else { c.fill(path, with: .color(shade)) }
        }
        if glows { g.drawLayer { $0.addFilter(.blur(radius: 2)); paint($0, color, 1.5) } }
        paint(g, color, 1)
        if width != nil { paint(g, Forge.hot, 0.35) }
    }
}

/// One frame of the movement, in the points of a 44mm watch.
enum ClockFace {
    @MainActor static func draw(_ date: Date, still: Bool, bpm: Double? = nil, in g: GraphicsContext) {
        let parts = ClockParts.shared.all, t = still ? 0 : date.timeIntervalSinceReferenceDate
        let hands = Movement.hands(date), middle = Movement.middle
        // The ring follows the seconds, so its lit tooth is the second hand.
        var a = Movement.angles(at: t)
        if !still {
            a.ring = hands.second - .pi / 2
            a.corners = Movement.corners.map { $0.angle(drivenBy: Movement.ring, at: a.ring) }
        }
        func place(_ name: String, at p: CGPoint, turned angle: Double = 0, opacity: Double = 1, shade: Bool = false) {
            guard let part = parts[name] else { return }
            var c = g
            c.translateBy(x: p.x, y: p.y)
            if shade { c.fill(Forge.circle(part.size / 2 - 2), with: .radialGradient(Gradient(colors: [.black.opacity(0.55), .clear]), center: .zero, startRadius: part.size * 0.34, endRadius: part.size / 2 - 2)) }
            c.opacity = opacity
            c.rotate(by: .radians(angle))
            c.draw(Image(decorative: part.image, scale: 1), in: CGRect(x: -part.size / 2, y: -part.size / 2, width: part.size, height: part.size))
        }
        if let back = parts["back"] { g.draw(Image(decorative: back.image, scale: 1), in: CGRect(origin: .zero, size: Movement.size)) }
        // The light behind the wheels breathes, and Kel's heart beats over it. Without a heart rate nothing beats.
        let beat = still ? 0 : bpm.map { HeartRate.glow(at: t, bpm: $0) } ?? 0
        place("light", at: middle, opacity: still ? 0.5 : (0.75 + 0.2 * sin(t * 1.3) + 0.05 * sin(t * 7.1)) * (1 - 0.85 * beat))
        if bpm != nil { place("heart", at: middle, opacity: still ? 0.25 : 0.12 + 0.88 * beat) } else { place("name", at: CGPoint(x: 92, y: 204)) }
        place("deep", at: middle, turned: a.deep)
        place("first", at: Movement.first.center, turned: a.first, shade: true)
        place("great", at: Movement.great.center, turned: a.great, shade: true)
        place("fourth", at: Movement.fourth.center, turned: a.fourth, shade: true)
        place("third", at: Movement.third.center, turned: a.third, shade: true)
        place("escape", at: Movement.escape.center, turned: a.escape)
        place("balance", at: Movement.balance, turned: a.balance, shade: true)
        for (cog, angle) in zip(Movement.corners, a.corners) { place("corner", at: cog.center, turned: angle) }
        place("ring", at: middle, turned: a.ring)
        place("chapter", at: middle)
        for hour in 1...12 {
            let at = Double(hour) / 12 * 2 * .pi
            // Embers flicker, each on its own.
            let glow = still ? 0.9 : 0.82 + 0.18 * sin(t * (1.1 + Double(hour % 4) * 0.37) + Double(hour) * 2.1)
            place("rune\(hour)", at: CGPoint(x: middle.x + 58.8 * sin(at), y: middle.y - 58.8 * cos(at)), opacity: glow)
        }
        if !still { place("seconds", at: CGPoint(x: middle.x + 71 * sin(hands.second), y: middle.y - 71 * cos(hands.second))) }
        place("hour", at: middle, turned: hands.hour)
        place("minute", at: middle, turned: hands.minute)
        place("pin", at: middle)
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
