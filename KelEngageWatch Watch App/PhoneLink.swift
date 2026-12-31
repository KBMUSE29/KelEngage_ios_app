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

    /// For a background wake: give the session a few seconds to hand over what it holds.
    func settle() async {
        for _ in 0..<25 where WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext[WatchPush.key] as? Data
        Task { @MainActor in if let context { self.apply(context) } }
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
        replyHandler([:])
    }

    nonisolated private static func show(_ message: [String: Any]) {
        guard let note = RunCueNote(message) else { return }
        Task { @MainActor in RunCues.shared.show(note) }
    }

    private func apply(_ data: Data) {
        guard let push = try? JSONDecoder().decode(WatchPush.self, from: data) else { return }
        store?.applyFromPhone(push)
    }
}
