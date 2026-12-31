import Foundation
import Testing
@testable import KelEngage_ios_app

/// Made-up streets: x meters east and y meters north of a spot in the ocean.
private func at(_ x: Double, _ y: Double) -> GeoPoint { GeoPoint(lat: y / 111_195, lon: x / 111_195) }
private func line(_ corners: [(Double, Double)]) -> [GeoPoint] { RouteGeometry.resampled(corners.map { at($0.0, $0.1) }, spacing: 20) }

struct RouteFollowerTests {
    /// Up a street, round a block, and back down the same street: Kel's 5 mile route has this shape.
    static let lollipop = line([(0, 0), (0, 400), (600, 400), (600, 1000), (6, 1000), (6, 400), (6, 0)])

    /// Runs along `path` with a fix every 5 m, a little to one side of it. Gives each place, and the turns called out.
    private func run(_ path: [GeoPoint], on route: [GeoPoint]) -> (places: [(along: Double, on: Bool)], called: [Int]) {
        var follower = RouteFollower(route), places: [(Double, Bool)] = [], called: [Int] = []
        let fixes = RouteGeometry.resampled(path, spacing: 5)
        for (i, p) in fixes.enumerated() {
            let heading = i >= 3 ? RouteGeometry.bearing(fixes[i - 3], p) : nil
            follower.move(to: GeoPoint(lat: p.lat + 0.00003, lon: p.lon + 0.00004), heading: heading)
            places.append((follower.place?.along ?? -1, follower.isOnLine))
            if let next = follower.nextTurn, next.meters <= 35, !called.contains(next.index) { called.append(next.index) }
        }
        return (places, called)
    }

    /// Kel's run of 2026-12-30: the place jumped to the end of the route seconds after the start.
    @Test func aRouteThatStartsAndEndsOnOneStreetKeepsItsPlace() {
        let route = Self.lollipop, seen = run(route, on: route)
        #expect(seen.places.first!.along < 30)
        for (a, b) in zip(seen.places, seen.places.dropFirst()) { #expect(abs(b.along - a.along) < 60) }
        #expect(seen.places.last!.along > RouteGeometry.length(route) - 30)
        #expect(seen.called == Array(RouteGeometry.turns(route).indices))
    }

    @Test func anOutAndBackKeepsToTheLegKelIsOn() {
        let route = line([(0, 0), (0, 800), (300, 800), (0, 800), (0, 0)]), seen = run(route, on: route)
        for (a, b) in zip(seen.places, seen.places.dropFirst()) { #expect(abs(b.along - a.along) < 80) }
        #expect(seen.places.last!.along > RouteGeometry.length(route) - 40)
    }

    /// The rest of that run: leaving the route, then going home down the first street of it.
    @Test func cuttingHomeNeverStartsTheRouteOver() {
        let seen = run(line([(0, 0), (0, 400), (600, 400), (600, 700), (150, 700), (150, 200), (0, 200), (0, 0)]), on: Self.lollipop)
        #expect(seen.places.contains { !$0.on })
        #expect(seen.places.last!.along > RouteGeometry.length(Self.lollipop) - 40)
        #expect(seen.called == seen.called.sorted())
    }

    /// A shortcut picks the turns up again farther on; a missed stretch isn't waited for.
    @Test func aShortcutPicksUpTheTurnsAhead() {
        let route = line([(0, 0), (0, 500), (500, 500), (500, 1000), (1000, 1000), (1000, 500), (1500, 500)])
        let seen = run(line([(0, 0), (0, 500), (250, 500), (250, 1000), (1000, 1000), (1000, 500), (1500, 500)]), on: route)
        #expect(seen.called.suffix(2) == [3, 4])
        #expect(seen.places.last!.along > RouteGeometry.length(route) - 30)
    }

    @Test func offTheLineThereIsNoTurn() {
        var follower = RouteFollower(Self.lollipop)
        follower.move(to: at(0, 380), heading: 0)
        #expect(follower.nextTurn != nil)
        follower.move(to: at(-200, 380), heading: 270)
        #expect(follower.nextTurn == nil && (follower.nearest?.offset ?? 0) > 150)
    }
}
