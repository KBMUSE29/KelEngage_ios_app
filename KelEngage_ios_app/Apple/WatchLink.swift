#if os(iOS)
import Foundation
import WatchConnectivity

/// Sends the lists to the Watch app straight after the phone refreshes them (WatchConnectivity), so the watch face is
/// current. Only the snapshot and inbox the watch can fetch itself; nothing else.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    private var lastSent: String?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(snapshot: Snapshot?, inbox: [InboxItem], host: String?) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let snapshot, let host else { return }
        let sentKey = (snapshot.at ?? "") + "|" + inbox.map(\.id).joined(separator: ",")
        guard sentKey != lastSent, let data = try? JSONEncoder().encode(WatchPush(host: host, snapshot: snapshot, inbox: inbox)),
              data.count < 60_000 else { return }
        lastSent = sentKey
        let message = [WatchPush.key: data]
        // A complication on the watch face gets about 50 wake-ups a day; otherwise the watch reads it when it next runs.
        if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.outstandingUserInfoTransfers.filter(\.isCurrentComplicationInfo).forEach { $0.cancel() }
            session.transferCurrentComplicationUserInfo(message)
        }
        try? session.updateApplicationContext(message)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
#endif
