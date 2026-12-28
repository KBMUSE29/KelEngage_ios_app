import AVFoundation
import Speech
import UIKit

/// Speech to text for a feedback item, with Apple's dictation on this iPhone and no keyboard. It starts only when Kel taps
/// Record Voice. The sound is never stored or sent; the words go into the draft.
@Observable
final class VoiceNote {
    static let shared = VoiceNote()

    enum Phase { case idle, starting, listening, finishing }
    private(set) var phase = Phase.idle
    /// What has been heard so far, the last few words still changing.
    var words: String { Self.joined(settled, changing) }
    var problem: String?
    var isOn: Bool { phase != .idle }

    private var settled = ""
    private var changing = ""
    @ObservationIgnored private var stopsWhenReady = false
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    private final class Ending { var isDone = false }
    struct Problem: LocalizedError { let errorDescription: String? }

    static func joined(_ a: String, _ b: String) -> String {
        [a, b].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func start() {
        guard phase == .idle else { return }
        phase = .starting
        settled = ""
        changing = ""
        problem = nil
        stopsWhenReady = false
        Task {
            do {
                try await listen()
                phase = .listening
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if stopsWhenReady { await stop() }
            } catch {
                problem = error.localizedDescription
                await finish()
            }
        }
    }

    /// Stops, and puts the words in the draft.
    func stop() async {
        switch phase {
        case .starting: stopsWhenReady = true
        case .listening:
            phase = .finishing
            // Long enough to finish the last words when the app is being left.
            let time = UIApplication.shared.beginBackgroundTask()
            await finish()
            UIApplication.shared.endBackgroundTask(time)
        case .idle, .finishing: break
        }
    }

    private func listen() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw Problem(errorDescription: "Engage can't use the microphone. Turn it on in the iPhone's Settings › Apps › Kel Engage.")
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) else {
            throw Problem(errorDescription: "Speech to text isn't available in this iPhone's language.")
        }
        let dictation = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [dictation]) { try await download.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [dictation]) else {
            throw Problem(errorDescription: "Speech to text isn't available on this iPhone.")
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let engine = AVAudioEngine()
        self.engine = engine
        let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        try Self.tap(engine.inputNode, to: format, input)

        let analyzer = SpeechAnalyzer(modules: [dictation])
        self.analyzer = analyzer
        reader = Task { [weak self] in
            do {
                for try await result in dictation.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        self?.settled = Self.joined(self?.settled ?? "", text)
                        self?.changing = ""
                    } else {
                        self?.changing = text
                    }
                }
            } catch {
                self?.problem = "Speech to text stopped: \(error.localizedDescription)"
            }
        }
        try await analyzer.start(inputSequence: sound)
        engine.prepare()
        try engine.start()
        // A phone call, or headphones coming or going, ends the note with what was heard.
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in await VoiceNote.shared.stop() }
            })
        }
    }

    /// The microphone's sound in the format dictation wants. It arrives on the audio thread, so nothing here is the main actor's.
    nonisolated private static func tap(_ node: AVAudioInputNode, to format: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation) throws {
        let natural = node.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, natural.channelCount > 0, let feed = feeder(from: natural, to: format, input) else {
            throw Problem(errorDescription: "The microphone isn't available right now.")
        }
        node.installTap(onBus: 0, bufferSize: 4096, format: natural) { buffer, _ in feed(buffer) }
    }

    /// Converts each piece of sound and hands it to dictation.
    nonisolated static func feeder(from natural: AVAudioFormat, to format: AVAudioFormat,
                                   _ input: AsyncStream<AnalyzerInput>.Continuation) -> (@Sendable (AVAudioPCMBuffer) -> Void)? {
        guard let converter = AVAudioConverter(from: natural, to: format) else { return nil }
        converter.primeMethod = .none
        nonisolated(unsafe) let convert = converter
        return { buffer in
            let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / natural.sampleRate).rounded(.up)) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            nonisolated(unsafe) var given = false
            nonisolated(unsafe) let sound = buffer
            var failure: NSError?
            convert.convert(to: out, error: &failure) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : sound
            }
            if failure == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
    }

    /// Whatever happened, what was heard is kept.
    private func finish() async {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        input?.finish()
        if let analyzer {
            // With no sound at all, neither Apple's finish nor its cancel ever returns, so this waits a few seconds at most
            // and then ends with what was heard.
            let reader = reader
            let ending = Ending()
            Task {
                do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch { await analyzer.cancelAndFinishNow() }
                await reader?.value
                ending.isDone = true
            }
            for _ in 0..<80 where !ending.isDone { try? await Task.sleep(for: .milliseconds(50)) }
            reader?.cancel()
        }
        engine = nil
        analyzer = nil
        input = nil
        reader = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let heard = words
        settled = ""
        changing = ""
        if !heard.isEmpty { FeedbackCenter.shared.append(heard) }
        phase = .idle
    }
}
