import HealthKit
import Observation

/// Kel's latest heart rate, for the clock's red pulse. Read only, shown here and never saved or sent anywhere. The Watch measures
/// every few minutes at rest and all the time in a workout, so the pulse keeps the latest measured rate, not each beat.
@Observable final class HeartRate {
    static let shared = HeartRate()
    /// Older than this, it says nothing about now: the pulse stops rather than guess.
    static let keeps: TimeInterval = 30 * 60

    private(set) var latest: (bpm: Double, at: Date)?
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var query: HKAnchoredObjectQuery?
    @ObservationIgnored private var starting = false
    private static let type = HKQuantityType(.heartRate)

    func bpm(at now: Date) -> Double? {
        guard let latest, now.timeIntervalSince(latest.at) < Self.keeps else { return nil }
        return latest.bpm
    }

    /// Asks once for leave to read (the Watch shows its own sheet), then follows new measurements while the clock shows.
    func start() async {
        guard query == nil, !starting, HKHealthStore.isHealthDataAvailable() else { return }
        starting = true
        defer { starting = false }
        try? await store.requestAuthorization(toShare: [], read: [Self.type])
        guard query == nil, !Task.isCancelled else { return }
        let recent = HKQuery.predicateForSamples(withStart: .now.addingTimeInterval(-Self.keeps), end: nil)
        let take: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, (any Error)?) -> Void = { _, samples, _, _, _ in
            guard let newest = samples?.compactMap({ $0 as? HKQuantitySample }).max(by: { $0.endDate < $1.endDate }) else { return }
            let bpm = newest.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), at = newest.endDate
            Task { @MainActor in HeartRate.shared.take(bpm, at: at) }
        }
        let q = HKAnchoredObjectQuery(type: Self.type, predicate: recent, anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: take)
        q.updateHandler = take
        store.execute(q)
        query = q
    }

    func stop() {
        if let query { store.stop(query) }
        query = nil
    }

    func take(_ bpm: Double, at date: Date) {
        guard (25...250).contains(bpm), date >= latest?.at ?? .distantPast else { return }
        latest = (bpm, date)
    }

    /// How brightly the pulse burns, 0 to 1, at a time in seconds: two beats close together, then rest, as a heart does.
    nonisolated static func glow(at t: Double, bpm: Double) -> Double {
        let beat = (t * bpm / 60).truncatingRemainder(dividingBy: 1)
        func bump(_ center: Double, _ width: Double) -> Double { exp(-pow((beat - center) / width, 2)) }
        return min(1, bump(0.12, 0.06) + 0.6 * bump(0.36, 0.08))
    }
}
