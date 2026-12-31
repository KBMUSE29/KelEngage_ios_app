import Foundation
import WatchConnectivity

/// Receives the lists straight from the iPhone (WatchConnectivity) whenever the phone refreshes them, so the watch face
/// stays current without the watch asking the Companion. The watch still works on its own when the phone is away.
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    private weak var store: WatchStore?

    func start(store: WatchStore) {
        self.store = store
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// A finished workout, for the iPhone to log. The system holds one copy until the phone is near, even if this app is closed; with the
    /// phone near, another goes straight there and wakes its app. The iPhone logs it once. (Only the second works in the simulator.)
    func send(_ finish: IntervalFinish) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferUserInfo(finish.message)
        if WCSession.default.isReachable { WCSession.default.sendMessage(finish.message, replyHandler: nil, errorHandler: nil) }
    }

    /// The sound of one set. Straight to a phone that's near, which answers with what it heard; the system's copy gets there whatever happens.
    func send(_ clip: VoiceClip, sound: URL) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferFile(sound, metadata: clip.message)
        if WCSession.default.isReachable, let data = try? Data(contentsOf: sound), data.count < 60_000 {
            WCSession.default.sendMessage(clip.message.merging([VoiceClip.soundKey: data]) { a, _ in a }, replyHandler: nil, errorHandler: nil)
        }
    }

    func send(_ end: VoiceEnd) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferUserInfo(end.message)
        if WCSession.default.isReachable { WCSession.default.sendMessage(end.message, replyHandler: nil, errorHandler: nil) }
    }

    /// The phone has its own copy now.
    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        guard error == nil else { return }
        try? FileManager.default.removeItem(at: transfer.file.fileURL)
        try? FileManager.default.removeItem(at: transfer.file.fileURL.deletingPathExtension().appendingPathExtension("json"))
    }

    /// Recordings whose transfer failed go again when the app next opens.
    private func sendLeftovers() {
        let sent = Set(WCSession.default.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        for file in (try? FileManager.default.contentsOfDirectory(at: VoiceRunner.folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "json" {
            let sound = file.deletingPathExtension().appendingPathExtension("m4a")
            guard !sent.contains(sound.lastPathComponent), let data = try? Data(contentsOf: file), let clip = try? JSONDecoder().decode(VoiceClip.self, from: data) else { continue }
            if FileManager.default.fileExists(atPath: sound.path) { WCSession.default.transferFile(sound, metadata: clip.message) } else { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// For a background wake: give the session a few seconds to hand over what it holds.
    func settle() async {
        for _ in 0..<25 where WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext[WatchPush.key] as? Data
        Task { @MainActor in
            if let context { self.apply(context) }
            if state == .activated { self.sendLeftovers() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context[WatchPush.key] as? Data
        Task { @MainActor in if let data { self.apply(data) } }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let data = userInfo[WatchPush.key] as? Data
        Self.show(userInfo)
        Task { @MainActor in if let data { self.apply(data) } }
    }

    /// A run guide cue while this app is open. The answer tells the phone it arrived.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Self.show(message)
        if let heard = VoiceHeard(message) { Task { @MainActor in VoiceRunner.shared.heard(heard) } }
        replyHandler([:])
    }

    nonisolated private static func show(_ message: [String: Any]) {
        guard let note = RunCueNote(message) else { return }
        Task { @MainActor in RunCues.shared.show(note) }
    }

    private func apply(_ data: Data) {
        guard let push = try? JSONDecoder().decode(WatchPush.self, from: data) else { return }
        if let workouts = push.workouts { SavedIntervals.shared.replace(workouts) }
        store?.applyFromPhone(push)
    }
}
