import AVFoundation
import SwiftUI
import WatchKit

// Say your sets (Kel, 2026-12-31): one tap, "12 goblet squats at 35 pounds", and it stops listening by itself. The microphone is on for
// those seconds only. The iPhone turns the sound into text (watchOS has no speech to text for apps) and keeps the workout for Kel to check.

/// When a recording is over: a moment of quiet after some speech, or too long with none.
nonisolated struct QuietStop {
    static let quiet: TimeInterval = 1.6, longest: TimeInterval = 15, patience: TimeInterval = 6
    /// How far above the room's own noise speech is, in decibels.
    static let above: Float = 10
    private var floor: Float = 0
    private var lastSpeech: TimeInterval?
    private(set) var spoke = false

    /// One reading of the level, `time` seconds in. True once it's over.
    mutating func isOver(level: Float, at time: TimeInterval) -> Bool {
        floor = min(floor, max(level, -60))
        // The first moment has the button's tap in it.
        if time > 0.3, level > floor + Self.above { lastSpeech = time; spoke = true }
        guard let lastSpeech else { return time >= Self.patience }
        return time - lastSpeech >= Self.quiet || time >= Self.longest
    }
}

/// The workout being said. It's written down, so it carries on if the app is closed in the middle.
@Observable final class VoiceRunner {
    static let shared = VoiceRunner()
    private static let file = "voice-workout.json"
    /// Recordings the phone doesn't have yet, each with its details beside it.
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "voice")

    struct Workout: Codable, Equatable {
        var id = UUID().uuidString.lowercased()
        var started = Date.now
        var clips: [String] = []
        var heard: [String: String] = [:]
        /// Said during the interval timer, which has the screen.
        var isTimed = false
    }

    private(set) var workout: Workout? { didSet { if let workout { Files.write(workout, to: Self.file) } else { Files.remove(Self.file) } } }
    private(set) var isListening = false
    private(set) var problem: String?
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var clip: VoiceClip?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var session: WKExtendedRuntimeSession?

    /// `line` for a few seconds after something happened: the interval timer needs the place for its round.
    private(set) var news: String?
    @ObservationIgnored private var fading: Task<Void, Never>?
    private func tellNews() {
        news = line
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.news = nil }
        }
    }

    var isShown: Bool { workout.map { !$0.isTimed } ?? false }

    /// The last set as the phone heard it, or that it's on its way.
    var line: String? {
        if isListening { return "Listening…" }
        if let problem { return problem }
        guard let last = workout?.clips.last else { return nil }
        return workout?.heard[last] ?? "Sent to your iPhone"
    }

    /// Without a timer, on its own screen.
    func start() {
        guard workout == nil else { return }
        problem = nil
        workout = Workout()
        keepRunning()
    }

    /// After the app was closed in the middle: back to it, or ended when it's long over.
    func restore() {
        guard workout == nil, let left: Workout = Files.read(Self.file) else { return }
        workout = left
        if left.isTimed || Date.now.timeIntervalSince(left.started) > 3 * 3600 { finish() } else { keepRunning() }
    }

    func tap() { if isListening { stop() } else { Task { await listen() } } }

    func heard(_ heard: VoiceHeard) {
        guard workout?.clips.contains(heard.clip) == true else { return }
        workout?.heard[heard.clip] = heard.text
        tellNews()
        WKInterfaceDevice.current().play(.click)
    }

    func finish(throwAway: Bool = false) {
        if isListening { stop() }
        session?.invalidate()
        session = nil
        guard let done = workout else { return }
        workout = nil
        problem = nil
        news = nil
        guard !done.clips.isEmpty else { return }
        PhoneLink.shared.send(VoiceEnd(workout: done.id, started: done.started, ended: .now, clips: done.clips, thrownAway: throwAway))
        if !throwAway { WKInterfaceDevice.current().play(.success) }
    }

    /// Keeps Engage in front with the wrist down, up to an hour, as the interval timer does. The microphone stays off.
    private func keepRunning() {
        let session = WKExtendedRuntimeSession()
        session.start()
        self.session = session
    }

    private func listen() async {
        guard !isListening, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        problem = nil
        guard await Self.mayRecord() else {
            problem = "Turn on the microphone: Settings, Privacy"
            tellNews()
            return
        }
        if workout == nil { workout = Workout(isTimed: true) }
        guard let workout else { return }
        let clip = VoiceClip(workout: workout.id, at: .now)
        #if DEBUG
        // The simulator has nobody to listen to: `-voiceClips <folder>` sends 1.m4a, 2.m4a and so on instead, one a tap.
        if let from = UserDefaults.standard.string(forKey: "voiceClips") {
            let sound = Self.folder.appending(path: clip.id + ".m4a")
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            isListening = true
            try? await Task.sleep(for: .seconds(2))
            isListening = false
            try? FileManager.default.copyItem(at: URL(filePath: from).appending(path: "\(workout.clips.count + 1).m4a"), to: sound)
            self.workout?.clips.append(clip.id)
            tellNews()
            PhoneLink.shared.send(clip, sound: sound)
            return
        }
        #endif
        do {
            let audio = AVAudioSession.sharedInstance()
            // Music on the watch keeps playing.
            try audio.setCategory(.playAndRecord, mode: .default, options: .mixWithOthers)
            try await audio.activate()
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let recorder = try AVAudioRecorder(url: Self.folder.appending(path: clip.id + ".m4a"), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 24_000])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw CocoaError(.featureUnsupported) }
            self.recorder = recorder
            self.clip = clip
            isListening = true
            tellNews()
            WKInterfaceDevice.current().play(.start)
        } catch {
            problem = "The microphone isn't available"
            tellNews()
            return
        }
        meter = Task { [weak self] in
            var quiet = QuietStop()
            while let self, let recorder = self.recorder, !Task.isCancelled {
                recorder.updateMeters()
                if quiet.isOver(level: recorder.averagePower(forChannel: 0), at: recorder.currentTime) || !recorder.isRecording {
                    self.stop(spoke: quiet.spoke)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private static func mayRecord() async -> Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "voiceClips") != nil { return true }
        #endif
        return await AVAudioApplication.requestRecordPermission()
    }

    /// `spoke` false: nothing was said, so there's nothing to send. A tap always sends.
    private func stop(spoke: Bool = true) {
        meter?.cancel()
        guard let recorder, let clip else { return }
        recorder.stop()
        self.recorder = nil
        self.clip = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard spoke else {
            recorder.deleteRecording()
            problem = "Didn't hear anything"
            tellNews()
            WKInterfaceDevice.current().play(.failure)
            return
        }
        workout?.clips.append(clip.id)
        tellNews()
        WKInterfaceDevice.current().play(.stop)
        try? JSONEncoder().encode(clip).write(to: Self.folder.appending(path: clip.id + ".json"))
        PhoneLink.shared.send(clip, sound: recorder.url)
    }
}

/// The microphone, beside the interval timer's buttons.
struct VoiceButton: View {
    private var runner: VoiceRunner { .shared }
    var body: some View {
        Button { runner.tap() } label: { Image(systemName: runner.isListening ? "waveform" : "mic.fill") }
            .tint(runner.isListening ? .red : .blue)
            .accessibilityLabel(runner.isListening ? "Stop listening" : "Say your set")
    }
}

/// Almost all of the screen is the button, so it's easy to hit between sets.
struct VoiceRunView: View {
    let runner: VoiceRunner
    @State private var ending = false

    var body: some View {
        VStack(spacing: 6) {
            Button { runner.tap() } label: {
                VStack(spacing: 6) {
                    Image(systemName: runner.isListening ? "waveform" : "mic.fill")
                        .font(.system(size: 34)).frame(height: 38)
                        .symbolEffect(.variableColor.iterative, isActive: runner.isListening)
                    Text(runner.line ?? "Tap and say your set").font(.headline).lineLimit(3).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                }
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .background((runner.isListening ? Color.red : .blue).opacity(0.35), in: .rect(cornerRadius: 22))
            .accessibilityLabel(runner.isListening ? "Stop listening" : "Say your set")
            .accessibilityValue(runner.line ?? "")
            HStack {
                if let workout = runner.workout {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(workout.started, style: .timer).monospacedDigit()
                        Text(workout.clips.count == 1 ? "1 set" : "\(workout.clips.count) sets").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 6)
                }
                Button("Finish") { if runner.workout?.clips.isEmpty == true { runner.finish() } else { ending = true } }
                    .tint(.green).fixedSize()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Finish?", isPresented: $ending) {
            Button("Finish") { runner.finish() }
            Button("Throw Away", role: .destructive) { runner.finish(throwAway: true) }
        } message: {
            Text("Check it on your iPhone. Nothing is logged until you save it there.")
        }
    }
}
