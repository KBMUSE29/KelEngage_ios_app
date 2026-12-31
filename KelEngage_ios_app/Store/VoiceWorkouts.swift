import AVFoundation
import Speech
import SwiftUI
import UserNotifications

/// A workout said to the watch, set by set, waiting for Kel to check.
struct SpokenWorkout: Codable, Equatable, Identifiable {
    struct Set: Codable, Equatable, Identifiable {
        let id: String
        let at: Date
        /// Nil until its sound is read; empty when there were no words in it.
        var text: String?
        var shown: String { switch text { case nil: "Not read yet"; case "": "Nothing could be made out"; case let text?: "“\(text)”" } }
    }
    let id: String
    var started: Date
    var ended: Date?
    var sets: [Set] = []
    /// Every recording the watch made, once it's over.
    var expected: [String]?

    var phrases: [String] { sets.compactMap(\.text).filter { !$0.isEmpty } }
    /// Over, and everything the watch recorded is here as text.
    var isComplete: Bool { expected.map { Swift.Set($0).isSubset(of: sets.filter { $0.text != nil }.map(\.id)) } ?? false }
    /// Complete, or long enough over that what's missing isn't coming: nothing said is kept out of sight.
    func isReady(_ now: Date = .now) -> Bool { !sets.isEmpty && (isComplete || now.timeIntervalSince(sets.last?.at ?? started) > 2 * 3600) }
}

/// Keeps what the watch sends until Kel saves or deletes it. The sound is deleted as soon as it's text.
@Observable final class VoiceBook {
    static let shared = VoiceBook()
    static let noticeID = NoticePlan.idPrefix + "voice"
    private(set) var workouts: [SpokenWorkout]
    /// Why the last sound couldn't be read. It's tried again when the app opens.
    private(set) var problem: String?
    /// Saved or deleted, so a late copy of a recording doesn't bring one back.
    @ObservationIgnored private var closed: [String]
    @ObservationIgnored private var isHearing = false
    @ObservationIgnored private let prefix: String
    @ObservationIgnored private let read: (URL) async throws -> String
    @ObservationIgnored private let tell: (VoiceHeard) -> Void

    init(prefix: String = "voice", read: @escaping (URL) async throws -> String = SpokenSound.text, tell: @escaping (VoiceHeard) -> Void = { WatchLink.shared.send($0) }) {
        self.prefix = prefix
        self.read = read
        self.tell = tell
        workouts = Files.read(prefix + "-workouts.json") ?? []
        closed = Files.read(prefix + "-closed.json") ?? []
    }

    var toCheck: [SpokenWorkout] { workouts.filter { $0.isReady() } }

    func sound(_ id: String) -> URL { URL.applicationSupportDirectory.appending(path: "\(prefix)-\(id).m4a") }
    private func keep() { Files.write(workouts, to: prefix + "-workouts.json") }

    func receive(_ clip: VoiceClip, sound data: Data) {
        guard !closed.contains(clip.workout) else { return }
        let i = place(clip.workout, started: clip.at)
        guard !workouts[i].sets.contains(where: { $0.id == clip.id }) else { return }
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try data.write(to: sound(clip.id), options: .atomic)
        } catch {
            problem = error.localizedDescription
            return
        }
        workouts[i].sets.append(.init(id: clip.id, at: clip.at))
        workouts[i].sets.sort { $0.at < $1.at }
        keep()
    }

    func receive(_ end: VoiceEnd) {
        guard !closed.contains(end.workout) else { return }
        if end.thrownAway { remove(end.workout); return }
        let i = place(end.workout, started: end.started)
        workouts[i].started = end.started
        workouts[i].ended = end.ended
        workouts[i].expected = end.clips
        keep()
    }

    private func place(_ id: String, started: Date) -> Int {
        if let i = workouts.firstIndex(where: { $0.id == id }) { return i }
        workouts.append(SpokenWorkout(id: id, started: started))
        return workouts.count - 1
    }

    func remove(_ id: String) {
        workouts.first { $0.id == id }?.sets.forEach { try? FileManager.default.removeItem(at: sound($0.id)) }
        workouts.removeAll { $0.id == id }
        closed = Array((closed.filter { $0 != id } + [id]).suffix(50))
        Files.write(closed, to: prefix + "-closed.json")
        keep()
    }

    /// Turns what waits into text, oldest first, and says so when a workout is ready.
    func hear() async {
        guard !isHearing else { return }
        isHearing = true
        defer { isHearing = false }
        var tried: Swift.Set<String> = []
        // Asked again each time round: more may arrive while one is read.
        while let next = workouts.lazy.flatMap(\.sets).first(where: { $0.text == nil && !tried.contains($0.id) }) {
            tried.insert(next.id)
            do {
                let text = try await read(sound(next.id))
                problem = nil
                guard let w = workouts.firstIndex(where: { $0.sets.contains { $0.id == next.id } }), let s = workouts[w].sets.firstIndex(where: { $0.id == next.id }) else { continue }
                workouts[w].sets[s].text = text
                keep()
                try? FileManager.default.removeItem(at: sound(next.id))
                tell(VoiceHeard(clip: next.id, text: text.isEmpty ? "Didn't catch that" : text))
            } catch {
                problem = error.localizedDescription
            }
        }
        for workout in workouts where workout.isComplete && !told.contains(workout.id) {
            told.insert(workout.id)
            await notify(workout)
        }
    }
    @ObservationIgnored private var told: Swift.Set<String> = []

    /// Only if Kel already allows notifications, and only while Engage isn't open.
    private func notify(_ workout: SpokenWorkout) async {
        guard prefix == "voice", UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Check your workout"
        content.body = workout.sets.count == 1 ? "1 set is ready to save." : "\(workout.sets.count) sets are ready to save."
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.noticeID, content: content, trigger: nil))
    }
}

/// A recording to text, with Apple's dictation on this iPhone. Nothing is sent anywhere.
enum SpokenSound {
    #if targetEnvironment(simulator)
    /// The simulator has no dictation: `-voiceTexts "12 squats|10 push-ups"` answers for it, one a recording.
    private static var standIns = UserDefaults.standard.string(forKey: "voiceTexts")?.split(separator: "|").map(String.init) ?? []
    #endif

    static func text(_ url: URL) async throws -> String {
        #if targetEnvironment(simulator)
        if !standIns.isEmpty { return standIns.removeFirst() }
        #endif
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) else {
            throw VoiceNote.Problem(errorDescription: "Speech to text isn't available in this iPhone's language.")
        }
        let dictation = DictationTranscriber(locale: locale, preset: .longDictation)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [dictation]) { try await download.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [dictation]) else {
            throw VoiceNote.Problem(errorDescription: "Speech to text isn't available on this iPhone.")
        }
        // In the format it asks for, as VoiceNote does: a file in another one may be refused.
        let file = try AVAudioFile(forReading: url)
        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        guard let sound = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(max(1, file.length))),
              let convert = VoiceNote.feeder(from: file.processingFormat, to: format, feed) else {
            throw VoiceNote.Problem(errorDescription: "The recording couldn't be read.")
        }
        if file.length > 0 { try file.read(into: sound); convert(sound) }
        feed.finish()
        guard sound.frameLength > 0 else { return "" }
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        let analyzer = SpeechAnalyzer(modules: [dictation])
        try await analyzer.setContext(context)
        let reader = Task {
            // Some presets never call their words final (`shortDictation`, macOS 26), so the last ones count either way.
            var settled = "", changing = ""
            for try await result in dictation.results {
                let text = String(result.text.characters)
                if result.isFinal { settled = VoiceNote.joined(settled, text); changing = "" } else { changing = text }
            }
            return VoiceNote.joined(settled, changing)
        }
        // With no sound at all Apple's finish never returns (see VoiceNote), so this ends it after a while.
        let limit = Task {
            try await Task.sleep(for: .seconds(20))
            reader.cancel()
            await analyzer.cancelAndFinishNow()
        }
        defer { limit.cancel() }
        if let end = try await analyzer.analyzeSequence(input) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await reader.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Helps it hear exercises as exercises.
    static let words = ["reps", "sets", "pounds", "body weight", "squats", "goblet squats", "deadlifts", "Romanian deadlifts", "lunges", "split squats", "push-ups", "pull-ups", "chin-ups",
                        "sit-ups", "crunches", "dips", "plank", "burpees", "bench press", "overhead press", "shoulder press", "bicep curls", "hammer curls", "triceps extensions",
                        "bent over rows", "dumbbell rows", "lat pulldown", "lateral raises", "chest fly", "leg press", "calf raises", "kettlebell swings", "mountain climbers", "jumping jacks"]
}

extension StoreCopy {
    /// Spoken sets as rows to check (derive-activity.js, fixed rules, no AI).
    func spokenSets(_ phrases: [String], date: String) -> ExerciseAnswer? {
        guard isComplete, let data = try? JSONSerialization.data(withJSONObject: ["phrases": phrases, "date": date]) else { return nil }
        return try? Rules.shared.derive("spokenSets", state: state(), revision: revision, today: ISO8601.localDay(), arg: String(decoding: data, as: UTF8.self), as: ExerciseAnswer.self)
    }
}

/// On Today and Exercise: workouts said to the watch that aren't saved yet.
struct VoiceWorkoutsSection: View {
    @Environment(\.storeSave) private var save
    @Binding var sheet: LogSheet?
    private var book: VoiceBook { .shared }

    var body: some View {
        let ready = save == nil ? [] : book.toCheck
        let waiting = save == nil ? nil : book.workouts.first { $0.ended != nil && !$0.isReady() }
        if !ready.isEmpty || waiting != nil {
            Section {
                ForEach(ready) { workout in
                    Button { sheet = .voice(workout) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Check your workout").foregroundStyle(Color.primary)
                                Text(Self.detail(workout)).font(.caption).foregroundStyle(Color.secondary)
                            }
                        } icon: { Image(systemName: "mic.fill") }
                    }
                }
                if let waiting {
                    Label("Reading your workout from the watch", systemImage: "waveform").foregroundStyle(.secondary)
                    if let problem = book.problem {
                        Text(problem).font(.caption).foregroundStyle(.orange)
                        Button("Try Again") { Task { await book.hear() } }
                        Button("Check Anyway") { sheet = .voice(waiting) }
                    }
                }
            } header: {
                Text("Said on Your Watch")
            }
        }
    }

    static func detail(_ workout: SpokenWorkout) -> String {
        let sets = workout.sets.count == 1 ? "1 set" : "\(workout.sets.count) sets", day = workout.started.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        guard let ended = workout.ended else { return "\(sets) · \(day)" }
        return "\(sets) · \(max(1, Int(ended.timeIntervalSince(workout.started) / 60))) min · \(day)"
    }
}
