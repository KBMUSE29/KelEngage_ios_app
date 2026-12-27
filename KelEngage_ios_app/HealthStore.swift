import CoreLocation
import Foundation
import HealthKit
import Observation

/// Read-only access to running workouts in HealthKit.
/// This type never requests share (write) permission and never saves samples.
@Observable
final class HealthStore {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private(set) var runs: [Run] = []
    private(set) var state: LoadState = .idle

    /// Runs given up front, for tests; the app starts empty and reads them from Health.
    init(runs: [Run] = []) {
        self.runs = runs
        if !runs.isEmpty { state = .loaded }
    }

    @ObservationIgnored let store = HKHealthStore()
    /// Workouts keyed by UUID, kept so detail queries can reference the original HKWorkout.
    @ObservationIgnored private var workouts: [UUID: HKWorkout] = [:]

    private static let heartRateType = HKQuantityType(.heartRate)
    private static let distanceType = HKQuantityType(.distanceWalkingRunning)
    private static let bpmUnit = HKUnit.count().unitDivided(by: .minute())

    private static let readTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(),
        HKSeriesType.workoutRoute(),
        HKQuantityType(.heartRate),
        HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.activeEnergyBurned),
    ]

    /// Requests read authorization, then loads the run list.
    func authorizeAndLoad() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            state = .failed("Health data is not available on this device.")
            return
        }
        state = .loading
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            // Registering before the first authorization fails, so register (again) once it's granted.
            await enableBackgroundDelivery()
            try await loadRuns()
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Background delivery

    /// Workouts trigger the upload; routes too, because the Workout app saves a run's route just after the run.
    private static let observedTypes: [HKSampleType] = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
    @ObservationIgnored private var isObserving = false
    @ObservationIgnored private var isObservingCalories = false

    /// Calls `onChange` whenever HealthKit saves a running workout or a workout route, including when HealthKit
    /// wakes the app in the background after a Watch run syncs to the phone. Call once, at launch.
    func observeWorkouts(onChange: @escaping @MainActor () async -> Void) {
        guard !isObserving, HKHealthStore.isHealthDataAvailable() else { return }
        isObserving = true
        let descriptors = [
            HKQueryDescriptor(sampleType: HKObjectType.workoutType(), predicate: HKQuery.predicateForWorkouts(with: .running)),
            HKQueryDescriptor(sampleType: HKSeriesType.workoutRoute(), predicate: nil),
        ]
        store.execute(HKObserverQuery(queryDescriptors: descriptors, updateHandler: Self.observerHandler(onChange)))
        Task { await enableBackgroundDelivery() }
    }

    /// Calls `onChange` when active energy is added; in the background, about once an hour. Call once, at launch.
    func observeActiveCalories(onChange: @escaping @MainActor () async -> Void) {
        guard !isObservingCalories, HKHealthStore.isHealthDataAvailable() else { return }
        isObservingCalories = true
        let descriptor = HKQueryDescriptor(sampleType: HKQuantityType(.activeEnergyBurned), predicate: nil)
        store.execute(HKObserverQuery(queryDescriptors: [descriptor], updateHandler: Self.observerHandler(onChange)))
    }

    private func enableBackgroundDelivery() async {
        try? await store.enableBackgroundDelivery(for: HKQuantityType(.activeEnergyBurned), frequency: .hourly)
        for type in Self.observedTypes {
            try? await store.enableBackgroundDelivery(for: type, frequency: .immediate)
        }
    }

    /// Built outside the main actor: HealthKit calls it on a background queue. HealthKit must be told when the
    /// work is done (`completion`), or it backs off future deliveries.
    nonisolated private static func observerHandler(
        _ onChange: @escaping @MainActor () async -> Void
    ) -> @Sendable (HKObserverQuery, Set<HKSampleType>?, @escaping HKObserverQueryCompletionHandler, (any Error)?) -> Void {
        { _, _, completion, error in
            guard error == nil else {
                completion()
                return
            }
            Task { @MainActor in
                await onChange()
                completion()
            }
        }
    }

    /// Fetches all running workouts, newest first, as summary `Run`s (no route or HR samples).
    func loadRuns() async throws {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForWorkouts(with: .running))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        let results = try await descriptor.result(for: store)
        workouts = Dictionary(uniqueKeysWithValues: results.map { ($0.uuid, $0) })
        runs = results.map(Self.makeRun)
    }

    /// Returns a copy of `run` with its route points and heart rate samples filled in.
    func loadDetails(for run: Run) async throws -> Run {
        guard let workout = workouts[run.id] else { return run }
        async let route = loadRoute(for: workout)
        async let heartRate = loadHeartRate(for: workout)
        var detailed = run
        detailed.route = try await route
        detailed.heartRateSamples = try await heartRate
        return detailed
    }

    // MARK: - Private

    private static func makeRun(from workout: HKWorkout) -> Run {
        let hrStats = workout.statistics(for: heartRateType)
        return Run(
            id: workout.uuid,
            start: workout.startDate,
            end: workout.endDate,
            duration: workout.duration,
            distance: workout.statistics(for: distanceType)?.sumQuantity()?.doubleValue(for: .meter()),
            avgHeartRate: hrStats?.averageQuantity()?.doubleValue(for: bpmUnit),
            maxHeartRate: hrStats?.maximumQuantity()?.doubleValue(for: bpmUnit)
        )
    }

    /// Reads every location from every route sample attached to the workout.
    private func loadRoute(for workout: HKWorkout) async throws -> [Run.RoutePoint] {
        let routeQuery = HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        var points: [Run.RoutePoint] = []
        for route in try await routeQuery.result(for: store) {
            // Swift-concurrency wrapper around HKWorkoutRouteQuery.
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                points.append(Run.RoutePoint(
                    t: location.timestamp,
                    lat: location.coordinate.latitude,
                    lon: location.coordinate.longitude,
                    alt: location.altitude
                ))
            }
        }
        return points
    }

    /// Reads heart rate samples recorded during the workout's time span.
    private func loadHeartRate(for workout: HKWorkout) async throws -> [Run.HeartRateSample] {
        let predicate = HKQuery.predicateForSamples(
            withStart: workout.startDate,
            end: workout.endDate,
            options: .strictStartDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: Self.heartRateType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).map {
            Run.HeartRateSample(t: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.bpmUnit))
        }
    }
}
