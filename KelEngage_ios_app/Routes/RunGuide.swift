#if os(iOS)
import Foundation
import CoreLocation
import Observation
import UIKit
import UserNotifications

/// Follows Kel along a saved route with GPS, also with the screen locked (background location).
/// Nothing is written to Apple Health; the Watch workout records the run as usual.
@Observable final class RunGuide: NSObject {
    enum Status { case ready, running, paused, ended }

    /// More than this many meters from the line…
    static let offRouteMeters = 30.0
    /// …for this long counts as off route.
    static let offRouteSeconds = 10.0
    /// Back under this counts as back on route (a gap, so the alert doesn't flicker at the edge).
    static let backOnRouteMeters = 20.0
    /// Fixes worse than this are ignored.
    static let worstAccuracy = 30.0
    /// Turn cue this far before a turn.
    static let turnCueMeters = 35.0

    let route: SavedRoute
    private var follower: RouteFollower

    private(set) var status: Status = .ready
    private(set) var authorization: CLAuthorizationStatus
    private(set) var trace: [GeoPoint] = []
    /// Meters run by GPS: the distance shown, on the route or not.
    private(set) var gpsDistance = 0.0
    private(set) var isOffRoute = false
    private(set) var offRouteHint = ""
    private(set) var finished = false
    private(set) var lastFix: CLLocation?

    private var startedAt: Date?
    private var resumedAt: Date?
    private var accumulated: TimeInterval = 0
    private var offSince: Date?
    private var announcedTurns = Set<Int>()
    private let manager = CLLocationManager()
    private let liveActivity = RunActivityController()

    init(route: SavedRoute) {
        self.route = route
        follower = RouteFollower(route.points)
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 3
        manager.pausesLocationUpdatesAutomatically = false
    }

    var total: Double { follower.total }

    func elapsed(at now: Date = .now) -> TimeInterval {
        accumulated + (resumedAt.map { now.timeIntervalSince($0) } ?? 0)
    }

    /// The next turn ahead, with its distance, while Kel is on the route.
    var nextTurn: (turn: RouteGeometry.Turn, index: Int, meters: Double)? {
        follower.nextTurn
    }

    // MARK: Controls

    func start() {
        guard status == .ready else { return }
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        startedAt = .now
        resumedAt = .now
        status = .running
        liveActivity.start(routeName: route.name, state: activityState)
        watch = .asking
        send(RunCueNote(cue: .start))
    }

    /// What the Lock Screen and Dynamic Island show.
    private var activityState: RunActivityAttributes.ContentState {
        let turn = nextTurn.flatMap { $0.meters <= 200 ? "\(Self.turnText($0.turn.angle)) · \(Int(($0.meters / 10).rounded() * 10)) m" : nil }
        return .init(
            distance: gpsDistance, clockStart: status == .running ? Date.now.addingTimeInterval(-elapsed()) : nil, elapsed: elapsed(),
            offRoute: isOffRoute, hint: isOffRoute ? offRouteHint : nil, nextTurn: turn, finished: finished)
    }

    func pause() {
        guard status == .running else { return }
        accumulated = elapsed()
        resumedAt = nil
        status = .paused
        liveActivity.update(activityState)
    }

    func resume() {
        guard status == .paused else { return }
        resumedAt = .now
        lastFix = nil  // don't count the distance moved while paused
        status = .running
        liveActivity.update(activityState)
    }

    func end() {
        guard status == .running || status == .paused else { return }
        accumulated = elapsed()
        resumedAt = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        status = .ended
        liveActivity.end(activityState)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["offroute", "turn", "finish"])
    }

    // MARK: Fixes

    private func handle(_ loc: CLLocation) {
        guard status == .running, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= Self.worstAccuracy else { return }
        let p = GeoPoint(loc.coordinate)
        if let last = lastFix {
            let d = loc.distance(from: last)
            // Skip jitter while standing still and jumps no runner makes (> 12 m/s).
            let dt = loc.timestamp.timeIntervalSince(last.timestamp)
            guard d >= 2 else { return }
            if dt > 0, d / dt > 12 { return }
            gpsDistance += d
        }
        lastFix = loc
        trace.append(p)

        follower.move(to: p, heading: heading(at: loc))
        guard let m = follower.nearest else { return }
        checkOffRoute(m, at: loc)
        checkTurns()
        // Near its end and most of its length run, so passing the end early on doesn't count.
        if !finished, follower.isOnLine, let place = follower.place, place.along >= total - 15, gpsDistance >= total * 0.8 {
            finished = true
            haptic(.success)
            notify(id: "finish", title: RunCue.finish.glyph, body: "Route complete: \(RouteFormat.miles(gpsDistance)) in \(RouteFormat.clock(elapsed())).", cue: .finish)
        }
        liveActivity.update(activityState)
    }

    private func checkOffRoute(_ m: RouteGeometry.Match, at loc: CLLocation) {
        let now = loc.timestamp
        if m.offset > Self.offRouteMeters {
            if offSince == nil { offSince = now }
            offRouteHint = hint(m, loc)
            let offCue = RunCue.offRoute(side: side(m, loc))
            let longEnough = now.timeIntervalSince(offSince!) >= Self.offRouteSeconds
            // Once each time Kel leaves the route: it's a plan, not something to stick to (Kel, 2026-12-31).
            if longEnough, !isOffRoute {
                isOffRoute = true
                haptic(.warning)
                notify(id: "offroute", title: "\(offCue.glyph) \(Self.rounded(m.offset)) m", body: "Off route. \(offRouteHint)", cue: offCue, meters: Self.rounded(m.offset))
            }
        } else {
            offSince = nil
            if isOffRoute, m.offset <= Self.backOnRouteMeters {
                isOffRoute = false
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["offroute"])
                notify(id: "offroute", title: RunCue.backOn.glyph, body: "Back on route.", sound: false, cue: .backOn)
            }
        }
    }

    private static func rounded(_ meters: Double) -> Int { Int((meters / 5).rounded() * 5) }

    private func side(_ m: RouteGeometry.Match, _ loc: CLLocation) -> String {
        RouteGeometry.side(of: m.point, from: GeoPoint(loc.coordinate), course: heading(at: loc))
    }

    private func hint(_ m: RouteGeometry.Match, _ loc: CLLocation) -> String {
        let meters = Self.rounded(m.offset)
        let side = side(m, loc)
        switch side {
        case "": return "The route is \(meters) m away."
        case "ahead", "behind you": return "The route is \(meters) m \(side)."
        default: return "The route is \(meters) m to your \(side)."
        }
    }

    /// Which way Kel is moving: from the last 15 m or more of the trace, else the GPS course.
    private func heading(at loc: CLLocation) -> Double? {
        let here = GeoPoint(loc.coordinate)
        if let past = trace.dropLast().last(where: { RouteGeometry.distance($0, here) >= 15 }) {
            return RouteGeometry.bearing(past, here)
        }
        return loc.course >= 0 && loc.speed > 0.5 ? loc.course : nil
    }

    private func checkTurns() {
        guard let next = nextTurn, next.meters <= Self.turnCueMeters, !announcedTurns.contains(next.index) else { return }
        announcedTurns.insert(next.index)
        haptic(.success)
        let cue = RunCue.turn(next.turn.angle), meters = Self.rounded(next.meters)
        notify(id: "turn", title: "\(cue.glyph) \(meters) m", body: "\(Self.turnText(next.turn.angle)) in \(meters) m.", cue: cue, meters: meters)
    }

    static func turnText(_ angle: Double) -> String {
        let dir = angle > 0 ? "right" : "left"
        switch abs(angle) {
        case 135...: return "U-turn"
        case 100...: return "Sharp \(dir)"
        default: return "Turn \(dir)"
        }
    }

    // MARK: The Watch

    /// Whether cues sent straight to the Watch arrive, shown on the run screen.
    enum WatchState { case unknown, asking, reached, sent, closed, missing }
    private(set) var watch: WatchState = .unknown

    private func send(_ note: RunCueNote) {
        WatchLink.shared.send(note) { [weak self] in self?.watch = $0 }
    }

    private func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    /// A local notification: it vibrates the locked phone and, with the phone locked, the Watch, which draws the cue as a
    /// big symbol over the Workout app (category `RunCue.category`). Titles are a symbol and a distance, no words.
    private func notify(id: String, title: String, body: String, sound: Bool = true, cue: RunCue, meters: Int? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = RunCue.category
        content.userInfo = meters.map { ["cue": cue.rawValue, "meters": $0] } ?? ["cue": cue.rawValue]
        if sound { content.sound = .default }
        content.interruptionLevel = .active
        // iOS gives the Watch a notification only while the phone is locked, so with the app open it's sent there directly.
        if UIApplication.shared.applicationState == .active { return send(RunCueNote(cue: cue, meters: meters)) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

extension RunGuide: CLLocationManagerDelegate {
    // The manager was made on the main thread, so it calls back there.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            for loc in locations { handle(loc) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated { authorization = status }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
#endif
