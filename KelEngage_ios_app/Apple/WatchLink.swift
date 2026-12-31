#if os(iOS)
import Foundation
import WatchConnectivity

/// Sends the lists to the Watch app straight after the phone refreshes them (WatchConnectivity), so the watch face is
/// current. Only the snapshot and inbox the watch can fetch itself; nothing else.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    /// What the watch face last got, without its time.
    private var lastSent: Data?
    /// The watch can be sent to now: the link is up, or the watch app was just installed or its face changed.
    var onReady: (() -> Void)?
    var onFinish: (() -> Void)?
    var onVoice: (() -> Void)?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(snapshot: Snapshot?, inbox: [InboxItem], host: String?) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let snapshot, let host else { return }
        guard let data = try? JSONEncoder().encode(WatchPush(host: host, snapshot: snapshot, inbox: inbox, workouts: IntervalBook.shared.workouts)), data.count < 60_000 else { return }
        let message = [WatchPush.key: data], content = Self.content(snapshot, inbox)
        // A complication on the watch face gets about 50 wake-ups a day, so only for lists that differ; otherwise the watch
        // reads them, with their newer time, when it next runs.
        if content != lastSent, session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.outstandingUserInfoTransfers.filter { $0.isCurrentComplicationInfo && $0.userInfo[RunCueNote.key] == nil }.forEach { $0.cancel() }
            session.transferCurrentComplicationUserInfo(message)
        }
        do {
            try session.updateApplicationContext(message)
            lastSent = content
        } catch {}
    }

    /// A run guide cue, right away: straight to the watch app when it's open, else by waking it, as a watch face update may.
    func send(_ note: RunCueNote, result: @escaping @MainActor (RunGuide.WatchState) -> Void) {
        guard WCSession.isSupported() else { return result(.missing) }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return result(.missing) }
        guard session.isReachable else { return result(wake(note)) }
        session.sendMessage(note.message, replyHandler: { @Sendable _ in
            Task { @MainActor in result(.reached) }
        }, errorHandler: { @Sendable _ in
            Task { @MainActor in result(self.wake(note)) }
        })
    }

    private func wake(_ note: RunCueNote) -> RunGuide.WatchState {
        let session = WCSession.default
        // Without a complication on the face, iOS holds it until the watch app is next opened: too late for a turn.
        guard session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 else { return .closed }
        session.transferCurrentComplicationUserInfo(note.message)
        return .sent
    }

    /// The lists without the time they were built, which is new each time even when nothing else is.
    static func content(_ snapshot: Snapshot, _ inbox: [InboxItem]) -> Data? {
        var snapshot = snapshot
        snapshot.at = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(WatchPush(host: "", snapshot: snapshot, inbox: inbox))
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in self.onReady?() }
    }
    /// A finished interval workout from the watch, held by the system or straight away; iOS wakes this app for both.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { Self.receive(userInfo) }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { Self.receive(message) }
    nonisolated private static func receive(_ message: [String: Any]) {
        if let finish = IntervalFinish(message) {
            Task { @MainActor in
                IntervalBook.shared.receive(finish)
                shared.onFinish?()
            }
        }
        if let clip = VoiceClip(message), let sound = message[VoiceClip.soundKey] as? Data { receive(clip, sound) }
        if let end = VoiceEnd(message) {
            Task { @MainActor in
                VoiceBook.shared.receive(end)
                shared.onVoice?()
            }
        }
    }
    /// iOS removes the file when this returns.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        if let clip = VoiceClip(file.metadata ?? [:]), let sound = try? Data(contentsOf: file.fileURL) { Self.receive(clip, sound) }
    }
    nonisolated private static func receive(_ clip: VoiceClip, _ sound: Data) {
        Task { @MainActor in
            VoiceBook.shared.receive(clip, sound: sound)
            shared.onVoice?()
        }
    }
    /// What was heard, for the watch to show if it's still open.
    func send(_ heard: VoiceHeard) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(heard.message, replyHandler: { @Sendable _ in }, errorHandler: nil)
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.lastSent = nil
            self.onReady?()
        }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
#endif
