import Charts
import SwiftUI

// Mind (IPHONE_PLAN §10, order 5): the three daily memory games and their progress, from the shared store and Engage
// web's own rules (mindDay, mindProgress, the seeded puzzles, spanStep and scoreWords). The day's first finished play is
// saved straight to the store once Kel Engage has switched (S-4); before that a play here is practice.

struct MindData: Decodable {
    struct Point: Decodable, Identifiable { let date: String, score: Double; var id: String { date } }
    struct Avg: Decodable, Identifiable { let date: String, avg: Double; var id: String { date } }
    struct Game: Decodable, Identifiable {
        let id: String, name: String, unit: String, how: String, why: String
        let start: Int?
        var count: Int? = nil
        let today: Double?, yesterday: Double?, best_before: Double?
        let best: Double, plays: Int
        let points: [Point], average: [Avg]
        let first_avg: Double?, recent_avg: Double?, change: Double?
        let this_week: Double?, last_week: Double?
        let month: String, month_best: Double?
    }
    let done: Int, total: Int, streak: Int, longest: Int
    let games: [Game]
}

/// The Mind tab: today's three games and Card Palace, with the streak at the top.
struct MindTab: View {
    var body: some View {
        NavigationStack { MindView() }
    }
}

struct MindView: View {
    @Environment(StoreCopy.self) private var copy
    @State private var model = DerivedModel<MindData>("mind")
    @State private var palace = DerivedModel<PalaceData>("palace")

    var body: some View {
        StoreGate(model: model) { m in
            List {
                Section {
                    HStack(spacing: 16) {
                        Gauge(value: Double(m.done), in: 0...Double(max(m.total, 1))) {
                            EmptyView()
                        } currentValueLabel: {
                            Text("\(m.done)/\(m.total)").font(.headline.monospacedDigit())
                        }
                        .gaugeStyle(.accessoryCircularCapacity)
                        .tint(m.done == m.total ? .green : .accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.done == m.total ? "All played today" : "\(m.total - m.done) to play today").font(.headline)
                            Label(m.streak == 1 ? "1-day streak" : "\(m.streak)-day streak", systemImage: "flame.fill")
                                .foregroundStyle(m.streak > 0 ? .orange : .secondary)
                            if m.longest > m.streak { Text("Longest: \(m.longest) days").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
                Section("Memory Games") {
                    ForEach(m.games) { game in
                        NavigationLink { MindGameView(gameID: game.id) } label: { gameRow(game) }
                    }
                }
                Section("Card Palace") {
                    NavigationLink { PalaceView() } label: { palaceRow }
                }
                Section {} footer: {
                    Text("Practice improves these skills and gives a steady measure. Evidence that games improve everyday memory is mixed: sleep, exercise and retrieval practice remain the main levers.")
                }
            }
            .listSectionSpacing(.compact)
        }
        .navigationTitle("Mind")
        .appPage()
        .onChange(of: copy.revision, initial: true) { palace.update(copy: copy) }
    }

    private func gameRow(_ game: MindData.Game) -> some View {
        HStack(spacing: 14) {
            Image(systemName: Self.icon(game.id))
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Color.purple.opacity(0.12), in: .rect(cornerRadius: 10))
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.name).font(.headline)
                Text(Self.line(game)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let score = game.today {
                Text(Num.whole(score)).font(.title3.bold().monospacedDigit()).foregroundStyle(.green)
            } else {
                Text("Play").font(.subheadline.bold()).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: .capsule).foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var palaceRow: some View {
        HStack(spacing: 14) {
            Image(systemName: "building.columns")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Color.indigo.opacity(0.12), in: .rect(cornerRadius: 10))
                .foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: 2) {
                if let p = palace.lists, p.has {
                    Text(p.name ?? "My palace").font(.headline)
                    Text("Level \(p.level ?? 1) of \(p.max_level ?? 1) · best \(p.best ?? 0) of \(p.cards ?? 0)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Card Palace").font(.headline)
                    Text("Set it up").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    static func icon(_ id: String) -> String {
        switch id {
        case "numbers": "number"
        case "grid": "square.grid.3x3.fill"
        case "words": "text.book.closed"
        default: "brain.head.profile"
        }
    }

    static func line(_ g: MindData.Game) -> String {
        let parts = [g.today.map { "Today \(Num.whole($0))" } ?? "Not played today",
                     g.yesterday.map { "yesterday \(Num.whole($0))" },
                     g.best_before.map { "best \(Num.whole($0))" }].compactMap { $0 }
        return parts.joined(separator: " · ")
    }
}

struct MindGameView: View {
    @State private var model = DerivedModel<MindData>("mind")
    @State private var playing = false
    let gameID: String

    var body: some View {
        StoreGate(model: model) { m in
            if let g = m.games.first(where: { $0.id == gameID }) {
                List {
                    Section {
                        Text(g.how)
                        Button(g.today == nil ? "Play" : "Practice", systemImage: "play.fill") { playing = true }
                            .labelStyle(.titleAndIcon)
                            .buttonStyle(.borderedProminent)
                    } footer: {
                        Text(g.today == nil ? "The first finished play of the day is the one kept." : "Today's score is kept: \(Num.whole(g.today!)) \(g.unit). Another play is practice.")
                    }
                    Section("Progress") {
                        if g.points.isEmpty {
                            Text("No plays in the last 30 days.").foregroundStyle(.secondary)
                        } else {
                            Chart {
                                ForEach(g.points) { PointMark(x: .value("Day", Num.date($0.date)), y: .value(g.unit, $0.score)).symbolSize(30) }
                                ForEach(g.average) { LineMark(x: .value("Day", Num.date($0.date)), y: .value("7-day average", $0.avg)).interpolationMethod(.monotone) }
                            }
                            .chartXScale(domain: Num.lastDays(30))
                            .frame(height: 180)
                        }
                        LabeledContent("Best", value: "\(Num.whole(g.best)) \(g.unit)")
                        if let b = g.month_best { LabeledContent("Best in \(g.month)", value: Num.whole(b)) }
                        if let t = g.this_week { LabeledContent("This week's average", value: Num.one(t)) }
                        if let l = g.last_week { LabeledContent("Last week's average", value: Num.one(l)) }
                        if let c = g.change, let f = g.first_avg, let r = g.recent_avg {
                            LabeledContent("Since your first week", value: "\(Num.one(f)) → \(Num.one(r)) (\(c >= 0 ? "+" : "")\(Num.one(c)))")
                        }
                        LabeledContent("Plays", value: "\(g.plays)")
                    }
                    Section("Why") { Text(g.why).font(.callout) }
                }
                .navigationTitle(g.name)
                .appPage()
                .fullScreenCover(isPresented: $playing) {
                    NavigationStack { MindPlayView(game: g, practice: g.today != nil) }
                }
            } else {
                ContentUnavailableView("Game Not Found", systemImage: "brain")
            }
        }
    }
}

/// A missed Number Span round: what was typed against what was shown, digit by digit.
struct SpanMiss: Equatable {
    struct Digit: Equatable { let text: String, isWrong: Bool }
    let typed: String
    let correct: String

    var digits: [Digit] {
        let right = Array(correct)
        return typed.enumerated().map { i, c in Digit(text: String(c), isWrong: i >= right.count || right[i] != c) }
    }
}

private struct SpanMissView: View {
    let miss: SpanMiss

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            row("Yours", miss.typed) { Text(yours) }
            row("Correct", miss.correct) { Text(miss.correct) }
        }
    }

    /// Wrong digits are red and underlined, so color isn't the only sign.
    private var yours: AttributedString {
        miss.digits.reduce(into: AttributedString()) { all, d in
            var c = AttributedString(d.text)
            if d.isWrong { c.foregroundColor = .red; c.underlineStyle = .single }
            all += c
        }
    }

    private func row(_ title: String, _ number: String, @ViewBuilder text: () -> Text) -> some View {
        GridRow {
            Text(title).font(.callout).foregroundStyle(.secondary)
            text().font(.title.monospaced()).lineLimit(1).minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(number.map(String.init).joined(separator: " "))")
    }
}

/// One play. Puzzles come from the web app's seeded generators; a span game climbs one step after each success and ends
/// after two misses at one length (NA.spanStep); the word list is scored by NA.scoreWords.
private struct MindPlayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(StoreCopy.self) private var copy
    let game: MindData.Game
    let practice: Bool

    struct Span: Codable { var level: Int; var misses: Int; var best: Int; var trial: Int; var done: Bool }
    enum Phase: Equatable { case ready, showing, answering, result(Bool), finished }

    @State private var span: Span?
    @State private var phase = Phase.ready
    @State private var sequence: [Int] = []
    @State private var digits = ""
    @State private var lit: Int?
    @State private var typed = ""
    /// The last Number Span round, when it was missed.
    @State private var miss: SpanMiss?
    @State private var tapped: [Int] = []
    @State private var rounds: [String] = []
    @State private var words: [String] = []
    @State private var wordResult: (score: Int, hits: [String], missed: [String])?
    @State private var saveText: String?
    @State private var salt = String(Int.random(in: 1000...999_999))
    @State private var slipped = false
    @State private var oops: String?
    @State private var oopsCell: Int?
    @State private var oopsN = 0
    private var wordCount: Int { game.count ?? 12 }
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 24) {
            switch game.id {
            case "words": wordsGame
            default: spanGame
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(game.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task { start() }
    }

    // MARK: Span games (numbers, grid)

    @ViewBuilder private var spanGame: some View {
        if let span {
            Text(span.done ? "Finished" : "Length \(span.level)").font(.headline)
            if !rounds.isEmpty { Text(rounds.joined(separator: " · ")).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        switch phase {
        case .ready:
            Button("Start", systemImage: "play.fill") { nextRound() }.buttonStyle(.borderedProminent)
        case .showing:
            if game.id == "numbers" {
                Text(lit.map { String($0) } ?? " ").font(.system(size: 96, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
            } else {
                grid(interactive: false)
            }
        case .answering:
            if game.id == "numbers" {
                TextField("Type the digits", text: $typed)
                    .keyboardType(.numberPad).font(.largeTitle.monospacedDigit()).multilineTextAlignment(.center)
                    .focused($focused)
                    .task { try? await Task.sleep(for: .milliseconds(400)); focused = true }
                Button("Check") { answer(typed.filter(\.isNumber) == digits) }.buttonStyle(.borderedProminent).disabled(typed.isEmpty)
            } else {
                grid(interactive: true)
                Text(oops ?? "Tap the squares in order").foregroundStyle(oops == nil ? .secondary : Color.red)
            }
        case .result(let right):
            Label(right ? "Right" : "Not quite", systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title2).foregroundStyle(right ? .green : .orange)
            if let miss { SpanMissView(miss: miss) }
            Button("Next") { nextRound() }.buttonStyle(.borderedProminent)
        case .finished:
            if let miss { SpanMissView(miss: miss) }
            finished(score: span?.best ?? 0)
        }
    }

    private func grid(interactive: Bool) -> some View {
        let size = 4
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(0..<size, id: \.self) { row in
                GridRow {
                    ForEach(0..<size, id: \.self) { col in
                        let cell = row * size + col
                        let on = lit == cell || (interactive && tapped.contains(cell))
                        RoundedRectangle(cornerRadius: 10)
                            .fill(interactive && oopsCell == cell ? Color.red : on ? Color.accentColor : Color.secondary.opacity(0.2))
                            .aspectRatio(1, contentMode: .fit)
                            .onTapGesture { if interactive { tap(cell) } }
                            .accessibilityLabel("Square \(cell + 1)")
                            .accessibilityAddTraits(interactive ? .isButton : [])
                    }
                }
            }
        }
        .frame(maxWidth: 340)
    }

    private func start() {
        if game.id == "words" {
            words = (try? decode([String].self, Rules.shared.call(lib: "NA", fn: "mindWords", argsJSON: json([ISO8601.localDay() + ":words" + salt, wordCount])))) ?? []
            phase = .showing
        } else {
            span = try? decode(Span.self, Rules.shared.call(lib: "NA", fn: "spanStart", argsJSON: json([game.id])))
        }
    }

    private func nextRound() {
        guard let s = span else { return }
        if s.done { phase = .finished; Task { await save(score: s.best) }; return }
        let seed = ISO8601.localDay() + ":" + game.id + ":" + String(s.trial) + salt
        typed = ""; miss = nil; tapped = []; slipped = false; oops = nil; oopsCell = nil
        if game.id == "numbers" {
            digits = (try? decode(String.self, Rules.shared.call(lib: "NA", fn: "mindNumbers", argsJSON: json([seed, s.level])))) ?? ""
            sequence = digits.compactMap { Int(String($0)) }
        } else {
            sequence = (try? decode([Int].self, Rules.shared.call(lib: "NA", fn: "mindGridPath", argsJSON: json([seed, s.level])))) ?? []
        }
        phase = .showing
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            for value in sequence {
                lit = value
                try? await Task.sleep(for: .milliseconds(800))
                lit = nil
                try? await Task.sleep(for: .milliseconds(250))
            }
            phase = .answering
        }
    }

    private func tap(_ cell: Int) {
        guard !tapped.contains(cell) else { return }
        tapped.append(cell)
        // The first wrong tap in a round doesn't count (H-20261224-1): the square flashes red and a line shows.
        if tapped.last != sequence[tapped.count - 1], !slipped {
            tapped.removeLast(); slipped = true; oopsCell = cell
            oops = (try? decode(String.self, Rules.shared.call(lib: "NA", fn: "mindOops", argsJSON: json([oopsN])))) ?? "Not that one. Try again."
            oopsN += 1
            Task { try? await Task.sleep(for: .milliseconds(600)); if oopsCell == cell { oopsCell = nil } }
            return
        }
        oops = nil
        if tapped.count == sequence.count || tapped.last != sequence[tapped.count - 1] {
            answer(tapped == sequence)
        }
    }

    private func answer(_ right: Bool) {
        guard let s = span else { return }
        if game.id == "numbers", !right { miss = SpanMiss(typed: typed.filter(\.isNumber), correct: digits) }
        rounds.append("\(s.level) \(right ? "✓" : "✗")")
        span = (try? decode(Span.self, Rules.shared.call(lib: "NA", fn: "spanStep", argsJSON: json([s, right] as [Any])))) ?? s
        if span?.done == true { phase = .finished; Task { await save(score: span?.best ?? 0) } } else { phase = .result(right) }
    }

    // MARK: Word list

    @ViewBuilder private var wordsGame: some View {
        switch phase {
        case .showing:
            Text("Study these \(wordCount) words. Picture each one along a walk through your home.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(words, id: \.self) { Text($0).font(.title3) }
            }
            Button("I'm Ready") { phase = .answering }.buttonStyle(.borderedProminent)
        case .answering:
            Text("Type every word you remember, in any order.").foregroundStyle(.secondary)
            TextField("Words", text: $typed, axis: .vertical)
                .lineLimit(4...8).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($focused)
                .task { try? await Task.sleep(for: .milliseconds(400)); focused = true }
            Button("Done") { scoreWords() }.buttonStyle(.borderedProminent)
                .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .finished:
            if let r = wordResult {
                finished(score: r.score)
                if !r.missed.isEmpty { Text("Missed: " + r.missed.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
        default:
            ProgressView()
        }
    }

    private func scoreWords() {
        struct Scored: Decodable { let score: Int; let hits: [String]; let missed: [String] }
        if let r = try? decode(Scored.self, Rules.shared.call(lib: "NA", fn: "scoreWords", argsJSON: json([words, typed] as [Any]))) {
            wordResult = (r.score, r.hits, r.missed)
            phase = .finished
            Task { await save(score: r.score) }
        }
    }

    // MARK: Result and saving

    @ViewBuilder private func finished(score: Int) -> some View {
        Text("\(score)").font(.system(size: 72, weight: .bold, design: .rounded))
        Text(game.unit).foregroundStyle(.secondary)
        if let saveText { Text(saveText).font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary) }
        Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
    }

    private func save(score: Int) async {
        guard !practice else { saveText = "Practice: today's first score is already kept."; return }
        guard copy.isSwitched, copy.commit != nil else {
            saveText = "Scores from the iPhone are kept once Kel Engage switches to the shared store. Until then, play in Kel Engage to keep today's score."
            return
        }
        do {
            let note = try await copy.save(.mindScore(game.id, score: score, max: game.id == "words" ? wordCount : nil))
            saveText = note ?? "Score saved."
        } catch {
            saveText = "Couldn't save the score: \(error.localizedDescription)"
        }
    }

    private func json(_ args: [Any]) -> String {
        let mapped: [Any] = args.map { a in
            if let s = a as? Span, let d = try? JSONEncoder().encode(s), let o = try? JSONSerialization.jsonObject(with: d) { return o }
            return a
        }
        let data = (try? JSONSerialization.data(withJSONObject: mapped)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(text.utf8))
    }
}
