import Foundation
import CoreLocation

/// A point on a route: latitude and longitude in degrees.
struct GeoPoint: Codable, Hashable {
    var lat: Double
    var lon: Double

    init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
    init(_ c: CLLocationCoordinate2D) { lat = c.latitude; lon = c.longitude }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    // Stored as [lat, lon] to keep route files small.
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        lat = try c.decode(Double.self)
        lon = try c.decode(Double.self)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode((lat * 1e6).rounded() / 1e6)
        try c.encode((lon * 1e6).rounded() / 1e6)
    }
}

/// Distances and positions along a route. Plain math, no MapKit, so it can be checked on its own.
enum RouteGeometry {
    static let earthRadius = 6_371_000.0

    /// Great-circle distance in meters.
    static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    static func length(_ points: [GeoPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// Distance from the start to each point.
    static func cumulative(_ points: [GeoPoint]) -> [Double] {
        var out = [Double](), total = 0.0
        for (i, p) in points.enumerated() {
            if i > 0 { total += distance(points[i - 1], p) }
            out.append(total)
        }
        return out
    }

    /// Initial bearing from a to b, degrees clockwise from north (0..<360).
    static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180, Δλ = (b.lon - a.lon) * .pi / 180
        let y = sin(Δλ) * cos(φ2), x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Signed difference b − a folded into −180...180 (positive = turn right).
    static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Drops points closer than `spacing` meters to the last kept one (the last point is always kept).
    static func thinned(_ points: [GeoPoint], spacing: Double) -> [GeoPoint] {
        guard var last = points.first else { return [] }
        var out = [last]
        for p in points.dropFirst() where distance(last, p) >= spacing {
            out.append(p); last = p
        }
        if let end = points.last, out.count > 1 || points.count > 1, out.last != end { out.append(end) }
        return out
    }

    /// Removes short dead-end spurs (the line goes out and comes back to the same spot within `maxSpur` meters),
    /// which walking directions add when a waypoint falls beside a cul-de-sac.
    static func withoutSpurs(_ points: [GeoPoint], maxSpur: Double = 400, tolerance: Double = 12) -> [GeoPoint] {
        var pts = points
        var i = 0
        while i < pts.count - 2 {
            var walked = 0.0, cut: Int?
            var j = i + 1
            while j < pts.count {
                walked += distance(pts[j - 1], pts[j])
                if walked > maxSpur { break }
                if j > i + 1, walked > 3 * tolerance, distance(pts[i], pts[j]) <= tolerance { cut = j }
                j += 1
            }
            if let cut { pts.removeSubrange((i + 1)...cut) } else { i += 1 }
        }
        return pts
    }

    /// Removes small loops: where the line crosses itself again within `maxLoop` meters, the loop between the two
    /// crossings is cut out and the line goes straight through the crossing point.
    static func withoutLoops(_ points: [GeoPoint], maxLoop: Double = 800) -> [GeoPoint] {
        guard points.count > 3 else { return points }
        // Flat projection around the route's first point: fine for the few kilometers a route spans.
        let o = points[0]
        let kx = cos(o.lat * .pi / 180) * earthRadius * .pi / 180, ky = earthRadius * .pi / 180
        func xy(_ q: GeoPoint) -> (Double, Double) { ((q.lon - o.lon) * kx, (q.lat - o.lat) * ky) }
        func geo(_ x: Double, _ y: Double) -> GeoPoint { GeoPoint(lat: o.lat + y / ky, lon: o.lon + x / kx) }
        /// Where segments p1–p2 and p3–p4 cross (strictly inside both), if they do.
        func crossing(_ p1: GeoPoint, _ p2: GeoPoint, _ p3: GeoPoint, _ p4: GeoPoint) -> GeoPoint? {
            let (x1, y1) = xy(p1), (x2, y2) = xy(p2), (x3, y3) = xy(p3), (x4, y4) = xy(p4)
            let d = (x2 - x1) * (y4 - y3) - (y2 - y1) * (x4 - x3)
            guard abs(d) > 1e-9 else { return nil }
            let t = ((x3 - x1) * (y4 - y3) - (y3 - y1) * (x4 - x3)) / d
            let u = ((x3 - x1) * (y2 - y1) - (y3 - y1) * (x2 - x1)) / d
            guard t > 0, t < 1, u > 0, u < 1 else { return nil }
            return geo(x1 + t * (x2 - x1), y1 + t * (y2 - y1))
        }
        var pts = points
        var i = 0
        while i < pts.count - 3 {
            // The farthest crossing within reach, so a loop with smaller loops inside goes in one cut.
            var walked = distance(pts[i], pts[i + 1]), cut: (j: Int, at: GeoPoint)?
            var j = i + 2
            while j < pts.count - 1 {
                walked += distance(pts[j - 1], pts[j])
                if walked > maxLoop { break }
                if let x = crossing(pts[i], pts[i + 1], pts[j], pts[j + 1]) { cut = (j, x) }
                j += 1
            }
            if let cut {
                pts.replaceSubrange((i + 1)...cut.j, with: [cut.at])
            } else {
                i += 1
            }
        }
        return pts
    }

    /// Clean Up: removes small loops and out-and-back jaunts that break up the flow of a run. Each removal is kept
    /// small (at most 800 m of loop or 500 m of jaunt, and never more than 40% of the route), so the route's
    /// intended shape, an out-and-back or a lap, stays.
    static func cleanedUp(_ points: [GeoPoint]) -> [GeoPoint] {
        let total = length(points)
        guard total > 0 else { return points }
        let noLoops = withoutLoops(points, maxLoop: min(800, total * 0.4))
        return withoutJaunts(noLoops, maxJaunt: min(500, total * 0.4), tolerance: 15)
    }

    /// Like `withoutSpurs`, but keeps turnarounds: when the line comes back to where the jaunt began and then keeps
    /// retracing the way it came (an out-and-back), that's the route's shape, not a mistake.
    static func withoutJaunts(_ points: [GeoPoint], maxJaunt: Double, tolerance: Double) -> [GeoPoint] {
        var pts = points
        var i = 0
        while i < pts.count - 2 {
            var walked = 0.0, cut: Int?
            var j = i + 1
            while j < pts.count {
                walked += distance(pts[j - 1], pts[j])
                if walked > maxJaunt { break }
                if j > i + 1, walked > 3 * tolerance, distance(pts[i], pts[j]) <= tolerance { cut = j }
                j += 1
            }
            if let cut, !retraces(pts, from: cut, before: i, tolerance: tolerance) {
                pts.removeSubrange((i + 1)...cut)
            } else {
                i += 1
            }
        }
        return pts
    }

    /// True when the line after `index` runs back along the line before `before` (checked 50 m on).
    private static func retraces(_ pts: [GeoPoint], from index: Int, before: Int, tolerance: Double) -> Bool {
        var walked = 0.0, k = index
        while k < pts.count - 1, walked < 50 {
            walked += distance(pts[k], pts[k + 1])
            k += 1
        }
        guard walked >= 50 else { return true }   // the route ends here: keep it as is
        let earlier = Array(pts[0...before])
        guard earlier.count > 1, let m = match(pts[k], on: earlier, cumulative: cumulative(earlier)) else { return false }
        return m.offset <= 2 * tolerance
    }

    /// Points every `spacing` meters along the line (start and end included).
    static func resampled(_ points: [GeoPoint], spacing: Double) -> [GeoPoint] {
        guard points.count > 1 else { return points }
        var out = [points[0]], carry = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let d = distance(a, b)
            guard d > 0 else { continue }
            var t = spacing - carry
            while t <= d {
                let f = t / d
                out.append(GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f))
                t += spacing
            }
            carry = d - (t - spacing)
        }
        if let end = points.last, out.last.map({ distance($0, end) > 1 }) ?? true { out.append(end) }
        return out
    }

    /// The spot `along` meters from the start (clamped to the route).
    static func point(at along: Double, on points: [GeoPoint], cumulative cum: [Double]) -> GeoPoint? {
        guard let first = points.first else { return nil }
        guard points.count > 1, along > 0 else { return first }
        guard along < cum[cum.count - 1] else { return points[points.count - 1] }
        var i = 0
        while i < points.count - 2, cum[i + 1] < along { i += 1 }
        let seg = cum[i + 1] - cum[i]
        let t = seg > 0 ? (along - cum[i]) / seg : 0
        let a = points[i], b = points[i + 1]
        return GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }

    /// The route from its start up to `along` meters, ending exactly there.
    static func head(_ points: [GeoPoint], upTo along: Double) -> [GeoPoint] {
        let cum = cumulative(points)
        guard let cut = point(at: along, on: points, cumulative: cum) else { return [] }
        var out = Array(zip(points, cum).prefix(while: { $0.1 < along }).map(\.0))
        if out.last.map({ distance($0, cut) > 0.5 }) ?? true { out.append(cut) }
        return out
    }

    /// The route from `along` meters to its end, starting exactly there.
    static func tail(_ points: [GeoPoint], from along: Double) -> [GeoPoint] {
        let cum = cumulative(points)
        guard let cut = point(at: along, on: points, cumulative: cum) else { return [] }
        let rest = zip(points, cum).filter { $0.1 > along }.map(\.0)
        return rest.first.map({ distance($0, cut) > 0.5 }) ?? true ? [cut] + rest : rest
    }

    /// The route with the stretch between `a` and `b` meters along it cut out and replaced by `middle`, or by a
    /// straight line when `middle` is nil or too short. `middle` may run either way; it's turned to go from the
    /// earlier spot to the later one. The two ends of the cut stay exactly where they were, so the line stays joined.
    /// Used to fix a stretch that snapping got wrong.
    static func splice(_ points: [GeoPoint], from a: Double, to b: Double, with middle: [GeoPoint]? = nil) -> [GeoPoint] {
        let lo = min(a, b), hi = max(a, b)
        guard points.count > 1, hi - lo > 1 else { return points }
        let head = head(points, upTo: lo), tail = tail(points, from: hi)
        guard let s = head.last, let e = tail.first else { return points }
        var mid = (middle?.count ?? 0) > 1 ? middle! : []
        if let f = mid.first, let l = mid.last, distance(f, e) + distance(l, s) < distance(f, s) + distance(l, e) {
            mid.reverse()
        }
        let line = resampled([s] + mid + [e], spacing: 5)
        return head + line.dropFirst() + tail.dropFirst()
    }

    /// Where a position falls on the route.
    struct Match: Equatable {
        /// Segment index: the match lies between points[segment] and points[segment + 1].
        var segment: Int
        /// Meters from the route's start to the matched spot.
        var along: Double
        /// Meters from the position to the route.
        var offset: Double
        var point: GeoPoint
    }

    /// The closest spot on the route to `p`, looking only at segments in `range` (all when nil).
    static func match(_ p: GeoPoint, on points: [GeoPoint], cumulative cum: [Double], segments range: Range<Int>? = nil) -> Match? {
        guard points.count > 1 else { return nil }
        let all = 0..<(points.count - 1)
        let r = range.map { $0.clamped(to: all) } ?? all
        guard !r.isEmpty else { return nil }
        // Flat projection around p: fine for the few hundred meters a segment spans.
        let kx = cos(p.lat * .pi / 180) * earthRadius * .pi / 180, ky = earthRadius * .pi / 180
        func xy(_ q: GeoPoint) -> (Double, Double) { ((q.lon - p.lon) * kx, (q.lat - p.lat) * ky) }
        var best: Match?
        for i in r {
            let (ax, ay) = xy(points[i]), (bx, by) = xy(points[i + 1])
            let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            let cx = ax + t * dx, cy = ay + t * dy
            let off = (cx * cx + cy * cy).squareRoot()
            if best == nil || off < best!.offset {
                let pt = GeoPoint(lat: p.lat + cy / ky, lon: p.lon + cx / kx)
                best = Match(segment: i, along: cum[i] + t * (cum[i + 1] - cum[i]), offset: off, point: pt)
            }
        }
        return best
    }

    /// A turn on the route: where it is (meters from the start) and how sharp (degrees, positive = right).
    struct Turn: Equatable {
        var along: Double
        var angle: Double
    }

    /// Turns sharper than `minAngle`. Headings are compared over 40 m before and after each spot, so the small
    /// jogs of a snapped path (crossing to the other sidewalk) wash out; bends within 60 m of each other count as one,
    /// by their net change of heading.
    static func turns(_ points: [GeoPoint], minAngle: Double = 45) -> [Turn] {
        let step = 10.0, k = 4
        let pts = resampled(points, spacing: step)
        guard pts.count > 2 * k + 1 else { return [] }
        func change(_ i: Int, _ j: Int) -> Double {
            turn(from: bearing(pts[max(0, i - k)], pts[i]), to: bearing(pts[j], pts[min(pts.count - 1, j + k)]))
        }
        // Peaks: the sharpest spot of each run of spots over the threshold.
        var peaks = [Int]()
        var i = k
        while i < pts.count - k {
            guard abs(change(i, i)) >= minAngle else { i += 1; continue }
            var best = i
            while i < pts.count - k, abs(change(i, i)) >= minAngle {
                if abs(change(i, i)) > abs(change(best, best)) { best = i }
                i += 1
            }
            peaks.append(best)
        }
        // Merge peaks close together and keep the ones whose net change is still a turn.
        var out = [Turn]()
        var g = 0
        while g < peaks.count {
            var h = g
            while h + 1 < peaks.count, Double(peaks[h + 1] - peaks[h]) * step <= 60 { h += 1 }
            let net = g == h ? change(peaks[g], peaks[g]) : change(peaks[g], peaks[h])
            if abs(net) >= minAngle {
                out.append(Turn(along: Double(peaks[g]) * step, angle: net))
            }
            g = h + 1
        }
        return out
    }

    /// "ahead", "left", "right" or "behind you": where `target` lies for someone heading `course` degrees.
    static func side(of target: GeoPoint, from p: GeoPoint, course: Double?) -> String {
        guard let course, course >= 0 else { return "" }
        let d = turn(from: course, to: bearing(p, target))
        if abs(d) > 135 { return "behind you" }
        if abs(d) < 35 { return "ahead" }
        return d > 0 ? "right" : "left"
    }
}

/// GPX 1.1 in and out: a track (`trk/trkseg/trkpt`) on export; tracks or routes (`rte/rtept`) on import.
enum GPX {
    static func document(name: String, points: [GeoPoint]) -> String {
        let pts = points.map { String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\"/>", $0.lat, $0.lon) }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Kel Engage" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(escape(name))</name>
            <trkseg>
        \(pts)
            </trkseg>
          </trk>
        </gpx>

        """
    }

    struct Parsed { var name: String?; var points: [GeoPoint] }

    /// Reads track points, or route points when there are none. Nil when the file has no points.
    static func parse(_ data: Data) -> Parsed? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() || !reader.trk.isEmpty || !reader.rte.isEmpty else { return nil }
        let pts = reader.trk.isEmpty ? reader.rte : reader.trk
        return pts.count > 1 ? Parsed(name: reader.name, points: pts) : nil
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var trk = [GeoPoint](), rte = [GeoPoint](), name: String?
        private var text = "", inName = false

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let el = element.split(separator: ":").last.map(String.init) ?? element
            if el == "trkpt" || el == "rtept", let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init),
               (-90...90).contains(lat), (-180...180).contains(lon) {
                if el == "trkpt" { trk.append(GeoPoint(lat: lat, lon: lon)) } else { rte.append(GeoPoint(lat: lat, lon: lon)) }
            }
            if el == "name", name == nil { inName = true; text = "" }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inName { text += string } }
        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            let el = element.split(separator: ":").last.map(String.init) ?? element
            if el == "name", inName {
                inName = false
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { name = String(t.prefix(80)) }
            }
        }
    }
}
