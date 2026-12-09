import Foundation

/// A plain, HealthKit-free representation of a single run.
/// Codable so it can be serialized to JSON for upload later.
struct Run: Identifiable, Hashable, Codable {
    /// The HealthKit workout UUID.
    let id: UUID
    let start: Date
    let end: Date
    /// Duration in seconds (excludes pauses, as reported by HealthKit).
    let duration: TimeInterval
    /// Distance in meters.
    let distance: Double?
    let avgHeartRate: Double?
    let maxHeartRate: Double?
    var route: [RoutePoint] = []
    var heartRateSamples: [HeartRateSample] = []

    struct RoutePoint: Hashable, Codable {
        let t: Date
        let lat: Double
        let lon: Double
        let alt: Double
    }

    struct HeartRateSample: Hashable, Codable {
        let t: Date
        let bpm: Double
    }

    var distanceMiles: Double? {
        distance.map { Measurement(value: $0, unit: UnitLength.meters).converted(to: .miles).value }
    }
}
