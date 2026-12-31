import Foundation

/// Finds Kel's place along a route from GPS fixes, for the turns ahead. Plain math, so it can be checked on its own.
struct RouteFollower {
    /// Farther than this many meters from the line is off it.
    static let reach = 30.0

    let points: [GeoPoint]
    let cumulative: [Double]
    let turns: [RouteGeometry.Turn]

    /// The last place found along the route.
    private(set) var place: RouteGeometry.Match?
    /// The spot on the line closest to Kel, whichever part of the route it's on.
    private(set) var nearest: RouteGeometry.Match?
    /// Whether `place` is where Kel is now.
    private(set) var isOnLine = false

    init(_ points: [GeoPoint]) {
        self.points = points
        cumulative = RouteGeometry.cumulative(points)
        turns = RouteGeometry.turns(points)
    }

    var total: Double { cumulative.last ?? 0 }

    /// The next turn ahead, while Kel is on the route.
    var nextTurn: (turn: RouteGeometry.Turn, index: Int, meters: Double)? {
        guard isOnLine, let place, let i = turns.firstIndex(where: { $0.along > place.along + 3 }) else { return nil }
        return (turns[i], i, turns[i].along - place.along)
    }

    /// Meters moved since the last place on the route: how far ahead the next one can be.
    private var moved = 0.0
    private var before: GeoPoint?

    /// `heading` is the way Kel is moving, in degrees, when it's known.
    /// Where the route uses a street twice, the closest line says little: the way Kel is moving and the distance since the last
    /// place tell the two apart.
    mutating func move(to p: GeoPoint, heading: Double?) {
        let step = before.map { RouteGeometry.distance($0, p) } ?? 0
        before = p
        moved += step
        nearest = RouteGeometry.match(p, on: points, cumulative: cumulative)
        let here = spots(near: p)
        guard !here.isEmpty else { isOnLine = false; return }
        let mine = here.filter { goes($0, heading) }
        if let last = place?.along {
            func closest(_ spots: [RouteGeometry.Match], within ahead: Double) -> RouteGeometry.Match? {
                spots.filter { $0.along > last - 30 && $0.along < last + ahead }.min { abs($0.along - last - moved) < abs($1.along - last - moved) }
            }
            // Around a corner the heading lags, so a spot right by the last place counts without it.
            if let next = closest(mine, within: moved * 1.5 + 60) ?? closest(here, within: step + 60) { return settle(next) }
            // Kel left the route and is back on it somewhere else: the first part ahead that goes the same way, else the last one behind.
            if let next = mine.first(where: { $0.along > last }) ?? mine.last { return settle(next) }
            isOnLine = false
        } else if let first = mine.first {
            settle(first)
        }
    }

    private mutating func settle(_ m: RouteGeometry.Match) { place = m; isOnLine = true; moved = 0 }

    /// Every part of the route within reach, in order: the closest spot of each stretch that is.
    private func spots(near p: GeoPoint) -> [RouteGeometry.Match] {
        var out: [RouteGeometry.Match] = [], last = -2
        for i in points.indices.dropLast() {
            guard let m = RouteGeometry.match(p, on: points, cumulative: cumulative, segments: i..<(i + 1)), m.offset <= Self.reach else { continue }
            // A stretch that turns back on itself within reach is two: out and back.
            if last == i - 1, let end = out.last, abs(RouteGeometry.turn(from: direction(end), to: direction(m))) < 90 {
                if m.offset < end.offset { out[out.count - 1] = m }
            } else { out.append(m) }
            last = i
        }
        return out
    }

    private func direction(_ m: RouteGeometry.Match) -> Double { RouteGeometry.bearing(points[m.segment], points[m.segment + 1]) }

    private func goes(_ m: RouteGeometry.Match, _ heading: Double?) -> Bool {
        heading.map { abs(RouteGeometry.turn(from: $0, to: direction(m))) <= 60 } ?? true
    }
}
