#if os(iOS)
import Foundation
import HealthKit

/// Keeps the day's active calories in Engage up to date from Apple Health, when the app opens and about hourly in the
/// background (Kel, 2026-12-27). Read only.
@Observable final class DailyCalories {
    static let key = "dailyCaloriesOn"
    struct Day: Equatable { let date: String, kcal: Double }

    private(set) var today: Double?
    private(set) var checkedAt: Date?
    @ObservationIgnored private var sent: [Day] = []
    @ObservationIgnored private var savedAt: Date?
    @ObservationIgnored private var isRunning = false

    var isOn: Bool { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }

    /// `soon`: Health said something changed, which is every minute or so on the move; ten minutes apart is enough.
    func sync(health: HealthStore, copy: StoreCopy, soon: Bool = false) async {
        guard isOn, !isRunning, copy.commit != nil else { return }
        if soon, let savedAt, savedAt.timeIntervalSinceNow > -600 { return }
        isRunning = true
        defer { isRunning = false }
        // Unreadable while the iPhone is locked: the next time gets it.
        guard let days = try? await health.activeCalories(days: 3) else { return }
        checkedAt = .now
        today = days.first { $0.date == ISO8601.localDay() }?.kcal
        guard !days.isEmpty, days != sent, copy.isComplete, copy.isSwitched else { return }
        // Not saved (no signal, say): the next check tries again.
        do { try await copy.save(.dailyActivity(days)); sent = days; savedAt = .now } catch {}
    }
}

extension StoreCopy.Save {
    static func dailyActivity(_ days: [DailyCalories.Day]) -> Self {
        let list = days.map { JSONValue.object(["date": .string($0.date), "kcal": .number($0.kcal), "id": .string(UUID().uuidString.lowercased())]) }
        return .change(.init(kind: "daily_activity", data: .object(["days": .array(list)]), newID: UUID().uuidString.lowercased()))
    }
}

extension HealthStore {
    /// Each day's active energy so far, in whole kilocalories, as the Health app adds it up (iPhone and Watch counted once).
    func activeCalories(days: Int, now: Date = .now) async throws -> [DailyCalories.Day] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let calendar = Calendar.current, midnight = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: 1 - days, to: midnight) else { return [] }
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned), predicate: HKQuery.predicateForSamples(withStart: start, end: now)),
            options: .cumulativeSum, anchorDate: midnight, intervalComponents: DateComponents(day: 1))
        let result = try await query.result(for: store)
        var out: [DailyCalories.Day] = []
        result.enumerateStatistics(from: start, to: now) { day, _ in
            if let sum = day.sumQuantity() { out.append(.init(date: ISO8601.localDay(day.startDate), kcal: sum.doubleValue(for: .kilocalorie()).rounded())) }
        }
        return out.filter { $0.kcal > 0 }
    }
}
#endif
