import Foundation
import Testing
@testable import KelEngage_ios_app

/// Settings › Setup Guide.
@MainActor struct SetupGuideTests {
    private let guides = SetupGuide.all(server: "https://companion.example/ ", bundleID: "com.example.app")

    @Test func everyStepHasItsOwnTickAndASafeLink() throws {
        #expect(Set(guides.map(\.id)).count == guides.count)
        for part in SetupGuide.Part.allCases { #expect(guides.contains { $0.part == part }) }
        let keys = guides.flatMap { g in g.steps.map(g.key) }
        #expect(Set(keys).count == keys.count && keys.allSatisfy { !$0.contains(" ") })
        for link in guides.flatMap(\.steps).compactMap(\.link) {
            let url = try #require(URL(string: link.url))
            #expect(url.scheme == "https" && url.host() != nil && url.query() == nil, "\(link.url)")
        }
    }

    @Test func theServersAddressFillsInOnceKnown() {
        let copies = guides.flatMap(\.steps).flatMap(\.copy)
        #expect(copies.contains("https://companion.example/kroger/callback") && copies.contains("https://companion.example/mcp/") && copies.contains("com.example.app"))
        let fresh = SetupGuide.all(server: "", bundleID: "com.example.app")
        #expect(!fresh.flatMap(\.steps).flatMap(\.copy).contains { $0.hasPrefix("/") })
        #expect(fresh.map { $0.steps.map(\.id) } == guides.map { $0.steps.map(\.id) })
    }

    /// What someone who buys the app has to do must never need GitHub, a server or a secret key.
    @Test func everyonesStepsNeedNoServerKeys() {
        let mine = guides.filter(\.part.isForEveryone)
        #expect(Set(["homelist", "kids", "camera", "sensors"]).isSubset(of: mine.map(\.id)))
        for step in mine.flatMap(\.steps) {
            #expect(!step.text.contains("GitHub") && step.link?.url.contains("github.com") != true && step.copy.isEmpty, "\(step.id)")
        }
    }

    @Test func whatIsStillBeingBuiltSaysSo() {
        let building = guides.filter(\.isBeingBuilt)
        #expect(Set(building.map(\.id)) == ["homelist", "kids", "sensors", "plaid", "store"])
        #expect(building.allSatisfy { $0.note != nil })
    }

    @Test func ticksAreKeptAndStartOverClearsOnlyItsOwn() {
        let a = guides[0], b = guides[1]
        let done: Set = [a.key(a.steps[0]), a.key(a.steps[1]), b.key(b.steps[0])]
        #expect(SetupGuide.done(SetupGuide.stored(done)) == done && SetupGuide.done("").isEmpty)
        #expect(a.doneCount(done) == 2)
        #expect(a.cleared(from: done) == [b.key(b.steps[0])])
    }
}
