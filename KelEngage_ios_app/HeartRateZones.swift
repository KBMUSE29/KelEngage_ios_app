import Foundation

/// Five heart-rate zones by the heart rate reserve method, as the Apple Watch figures them
/// (Watch app › Workout › Heart Rate): the reserve is maximum − resting, and zones 2…5 start at
/// 60, 70, 80 and 90 % of it above resting, less one beat, which is how the Watch rounds. Kel's Watch shows
/// resting 58 and maximum 178, so: zone 1 under 129, 129–140, 141–152, 153–164, 165 and up.
/// Apple updates resting and maximum on the first of each month; copy them into Settings to keep the zones the same.
struct HeartRateZones: Hashable {
    static let defaultMaxHeartRate = 178.0
    static let defaultRestingHeartRate = 58.0
    static let storageKey = "zoneMaxHeartRate"
    static let restingStorageKey = "zoneRestingHeartRate"

    let restingHeartRate: Double
    let maxHeartRate: Double

    /// The zones from Settings (the same values the run screen's @AppStorage reads).
    static var current: HeartRateZones {
        let max = UserDefaults.standard.double(forKey: storageKey)
        let resting = UserDefaults.standard.double(forKey: restingStorageKey)
        return HeartRateZones(restingHeartRate: resting >= 30 ? resting : defaultRestingHeartRate,
                              maxHeartRate: max >= 100 ? max : defaultMaxHeartRate)
    }

    /// Where zones 2…5 start, as shares of the reserve above resting.
    static let thresholds: [Double] = [0.6, 0.7, 0.8, 0.9]

    /// The bpm at which zones 2, 3, 4 and 5 start.
    var lowerBounds: [Int] {
        let reserve = maxHeartRate - restingHeartRate
        return Self.thresholds.map { Int((restingHeartRate + $0 * reserve).rounded()) - 1 }
    }

    /// The zone (1…5) for a heart rate.
    func zone(for bpm: Double) -> Int {
        let beat = Int(bpm.rounded())
        return 1 + lowerBounds.filter { beat >= $0 }.count
    }

    /// The bpm range of a zone, high excluded, e.g. zone 3 at resting 58 / max 178 → 141..<153.
    func range(of zone: Int) -> (low: Int?, high: Int?) {
        let bounds = lowerBounds
        let low = zone > 1 ? bounds[zone - 2] : nil
        let high = zone < 5 ? bounds[zone - 1] : nil
        return (low, high)
    }

    func label(of zone: Int) -> String {
        switch range(of: zone) {
        case let (nil, high?): return "Zone \(zone) · under \(high)"
        case let (low?, nil): return "Zone \(zone) · \(low)+"
        case let (low?, high?): return "Zone \(zone) · \(low)–\(high - 1)"
        default: return "Zone \(zone)"
        }
    }

    /// The heart rate at a moment: the latest sample at or before it, or the first sample for moments before any.
    /// `samples` must be sorted by time. Nil when there are no samples.
    static func bpm(at time: Date, in samples: [Run.HeartRateSample]) -> Double? {
        guard let first = samples.first else { return nil }
        var lo = 0, hi = samples.count - 1
        guard time >= first.t else { return first.bpm }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].t <= time { lo = mid } else { hi = mid - 1 }
        }
        return samples[lo].bpm
    }

    /// A stretch of route in one zone. Consecutive segments share their boundary point so the line has no gaps.
    struct Segment: Hashable {
        let zone: Int?
        let points: [Run.RoutePoint]
    }

    /// Splits a route into runs of the same zone. With no heart-rate samples the whole route is one segment, zone nil.
    func segments(route: [Run.RoutePoint], samples: [Run.HeartRateSample]) -> [Segment] {
        guard !route.isEmpty else { return [] }
        let sorted = samples.sorted { $0.t < $1.t }
        guard !sorted.isEmpty else { return [Segment(zone: nil, points: route)] }
        var result: [Segment] = []
        var current: [Run.RoutePoint] = []
        var currentZone: Int?
        for point in route {
            let z = Self.bpm(at: point.t, in: sorted).map(zone(for:))
            if current.isEmpty {
                currentZone = z
                current = [point]
            } else if z == currentZone {
                current.append(point)
            } else {
                current.append(point)
                result.append(Segment(zone: currentZone, points: current))
                current = [point]
                currentZone = z
            }
        }
        // A lone carried-over boundary point adds nothing once the previous segment already ends on it.
        if current.count > 1 || result.isEmpty {
            result.append(Segment(zone: currentZone, points: current))
        }
        return result
    }

    /// Seconds spent in each zone (index 0 = zone 1), counting each sample until the next one.
    /// The last sample counts until `end`, at most 60 s.
    func timeInZones(samples: [Run.HeartRateSample], end: Date) -> [TimeInterval] {
        let sorted = samples.sorted { $0.t < $1.t }
        var totals = [TimeInterval](repeating: 0, count: 5)
        for (i, sample) in sorted.enumerated() {
            let next = i + 1 < sorted.count ? sorted[i + 1].t : min(end, sample.t.addingTimeInterval(60))
            totals[zone(for: sample.bpm) - 1] += max(0, next.timeIntervalSince(sample.t))
        }
        return totals
    }
}
