import Foundation
import Testing
@testable import KelEngageWatch_Watch_App

struct RunCuesTests {
    @Test func aCueShowsOverTheOpenAppUnlessItsLate() {
        let cues = RunCues(), note = RunCueNote(cue: .left, meters: 35)
        cues.show(note, isOpen: true, now: note.at + 60)
        #expect(cues.shown == nil)
        cues.show(note, isOpen: true, now: note.at + 1)
        #expect(cues.shown == note)
        cues.hide()
        #expect(cues.shown == nil)
    }
}
