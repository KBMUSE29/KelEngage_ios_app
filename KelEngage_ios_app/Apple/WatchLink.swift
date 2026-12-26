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

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(snapshot: Snapshot?, inbox: [InboxItem], host: String?) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let snapshot, let host else { return }
        guard let data = try? JSONEncoder().encode(WatchPush(host: host, snapshot: snapshot, inbox: inbox)), data.count < 60_000 else { return }
        let message = [WatchPush.key: data], content = Self.content(snapshot, inbox)
        // A complication on the watch face gets about 50 wake-ups a day, so only for lists that differ; otherwise the watch
        // reads them, with their newer time, when it next runs.
        if content != lastSent, session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.outstandingUserInfoTransfers.filter(\.isCurrentComplicationInfo).forEach { $0.cancel() }
            session.transferCurrentComplicationUserInfo(message)
        }
        do {
            try session.updateApplicationContext(message)
            lastSent = content
        } catch {}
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
