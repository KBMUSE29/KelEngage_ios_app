import Foundation
import Testing
@testable import KelEngageWatch_Watch_App

@MainActor struct VoiceWorkoutTests {
    /// When it stops, for a level at each tenth of a second.
    private func stops(_ level: (Double) -> Float) -> (at: Double, spoke: Bool) {
        var quiet = QuietStop()
        for i in 0..<200 { if quiet.isOver(level: level(Double(i) / 10), at: Double(i) / 10) { return (Double(i) / 10, quiet.spoke) } }
        return (.infinity, quiet.spoke)
    }

    @Test func stopsByItselfOnceKelIsQuiet() {
        let calm = stops { (1...4).contains($0) ? -15 : -50 }
        #expect(calm.spoke && (5.5...5.8).contains(calm.at))
        // A loud gym, and a pause for breath in the middle.
        let loud = stops { (1...2).contains($0) || (3...4).contains($0) ? -8 : -28 }
        #expect(loud.spoke && (5.5...5.8).contains(loud.at))
    }

    @Test func givesUpWithNothingSaidAndNeverGoesOnForLong() {
        let silent = stops { _ in -45 }
        #expect(!silent.spoke && silent.at == 6)
        let endless = stops { $0 < 0.5 ? -40 : -10 }
        #expect(endless.spoke && endless.at == 15)
    }
}
