import Foundation
import Testing
@testable import KelEngage_ios_app

@MainActor
struct CheckOffExitTests {
    private struct Row: Identifiable { let id: String }
    private static func rows(_ ids: String) -> [Row] { ids.map { Row(id: String($0)) } }

    @Test func fiveExitsAndNeverTheSameTwiceInARow() throws {
        let defaults = try #require(UserDefaults(suiteName: "exit-test"))
        defer { defaults.removePersistentDomain(forName: "exit-test") }
        let picked = (0..<300).map { _ in CheckOffExit.pick(defaults) }
        #expect(zip(picked, picked.dropFirst()).allSatisfy { $0 != $1 })
        #expect(Set(picked).count == 5 && CheckOffExit.allCases.count == 5)
    }

    /// The row stays where it was after the list drops it, then goes.
    @Test func aCheckedOffRowStaysAWhileThenLeaves() async throws {
        let leaving = LeavingRows<Row>(pause: .milliseconds(300))
        leaving.update(Self.rows("abc"))
        leaving.checkedOff("b")
        leaving.update(Self.rows("ac"))
        #expect(leaving.with(Self.rows("ac")).map(\.id) == ["a", "b", "c"])
        #expect(leaving.rows["b"]?.isExiting == false)
        for _ in 0..<100 where !leaving.rows.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(leaving.with(Self.rows("ac")).map(\.id) == ["a", "c"])
    }

    /// One that couldn't be saved is still in the list: it goes back to normal without leaving.
    @Test func aRowThatWasNotSavedNeverLeaves() async throws {
        let leaving = LeavingRows<Row>(pause: .milliseconds(50), giveUp: .milliseconds(200))
        leaving.update(Self.rows("ab"))
        leaving.checkedOff("a")
        var exited = false
        for _ in 0..<100 where !leaving.rows.isEmpty {
            exited = exited || leaving.rows["a"]?.isExiting == true
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!exited && leaving.with(Self.rows("ab")).map(\.id) == ["a", "b"])
    }
}
