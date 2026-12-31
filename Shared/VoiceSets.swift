import Foundation

// Sets said to the watch (Kel, 2026-12-31): the watch records a few seconds at a time, the iPhone turns them into text and Kel checks
// the workout there before it's saved.

/// What goes between the two as one value in a WatchConnectivity message.
nonisolated protocol LinkMessage: Codable { static var key: String { get } }
extension LinkMessage {
    nonisolated var message: [String: Any] { (try? JSONEncoder().encode(self)).map { [Self.key: $0] } ?? [:] }
    nonisolated init?(_ message: [String: Any]) {
        guard let data = message[Self.key] as? Data, let made = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = made
    }
}

/// One recording. Its sound goes beside it, and may arrive twice.
nonisolated struct VoiceClip: LinkMessage, Equatable {
    static let key = "voiceClip", soundKey = "sound"
    var id = UUID().uuidString.lowercased()
    let workout: String
    let at: Date
}

/// The workout is over, with every recording it had, so the phone knows when it has them all.
nonisolated struct VoiceEnd: LinkMessage, Equatable {
    static let key = "voiceEnd"
    let workout: String
    let started: Date, ended: Date
    let clips: [String]
    var thrownAway = false
}

/// What the phone heard, for the watch to show.
nonisolated struct VoiceHeard: LinkMessage, Equatable {
    static let key = "voiceHeard"
    let clip: String, text: String
}
