#if os(iOS)
import SwiftUI
import MapKit
import UIKit.UIGestureRecognizerSubclass
import CoreLocation

/// The route being drawn: one line, with an undo history of earlier versions.
@Observable final class RouteDraft {
    enum DrawMode: String, CaseIterable { case freehand = "Freehand", snap = "Snap to paths" }

    private(set) var points: [GeoPoint] = []
    private var history: [[GeoPoint]] = []
    /// The stroke under the finger right now.
    private(set) var stroke: [GeoPoint] = []
    var mode: DrawMode = .snap
    private(set) var snappingCount = 0
    var message: String?

    /// A spot picked on the line (with Draw off): drag it to steer the route, or trim at it.
    var node: GeoPoint?
    private var nodeAlong: Double?
    /// Where the finger is while the node is dragged.
    private(set) var dragTo: GeoPoint?
    /// Meters either side of the node that a drag re-routes.
    static let reshapeSpan = 200.0

    var isSnapping: Bool { snappingCount > 0 }
    var canUndo: Bool { !history.isEmpty }
    var start: GeoPoint? { points.first ?? stroke.first }
    var end: GeoPoint? { points.count > 1 ? points.last : nil }
    /// The route's length right now: with a stretch cut out, the two pieces left plus any line being drawn.
    var distance: Double {
        let drawing = RouteGeometry.length(stroke) + RouteGeometry.length(fixStroke)
        if fixCut, let pieces = cutPieces { return RouteGeometry.length(pieces.head) + RouteGeometry.length(pieces.tail) + drawing }
        return RouteGeometry.length(points) + drawing
    }

    init(existing: [GeoPoint]? = nil) {
        if let existing, existing.count > 1 { points = existing }
    }

    private func remember() {
        history.append(points)
        if history.count > 50 { history.removeFirst() }
    }

    // MARK: Drawing

    func strokeChanged(_ p: GeoPoint) {
        if stroke.isEmpty {
            node = nil
            // A new stroke continues from the route's end, wherever the finger lands.
            stroke = [points.last ?? p]
            if !points.isEmpty { stroke.append(p) }
            return
        }
        if let last = stroke.last, RouteGeometry.distance(last, p) >= 3 { stroke.append(p) }
    }

    func strokeEnded() {
        let drawn = RouteGeometry.thinned(stroke, spacing: 5)
        stroke = []
        guard drawn.count > 1 else {
            // A tap with nothing drawn yet sets the start point.
            if points.isEmpty, let p = drawn.first { remember(); points = [p] }
            return
        }
        append(drawn)
    }

    func undo() {
        guard let last = history.popLast() else { return }
        points = last
        node = nil
        cancelFix()
    }

    func clear() {
        remember()
        points = []
        stroke = []
        node = nil
        cancelFix()
    }

    func closeLoop() {
        guard let s = start, let e = points.last, points.count > 1, RouteGeometry.distance(s, e) > 10 else { return }
        node = nil
        append(RouteGeometry.resampled([e, s], spacing: 5))
    }

    func outAndBack() {
        guard points.count > 1 else { return }
        remember()
        node = nil
        points += points.reversed().dropFirst()
    }

    // MARK: Node: pick, drag, trim

    /// Puts the node on the line at the spot nearest `p`, if the line is within `tolerance` meters; else clears it.
    func pick(near p: GeoPoint, tolerance: Double) {
        guard let m = RouteGeometry.match(p, on: points, cumulative: RouteGeometry.cumulative(points)), m.offset <= tolerance else {
            node = nil
            return
        }
        node = m.point
        nodeAlong = m.along
    }

    func nodeDragged(to p: GeoPoint) { dragTo = p }

    /// The stretch a drag replaces, as meters along the route.
    private var reshapeRange: (from: Double, to: Double)? {
        guard let along = nodeAlong, points.count > 1 else { return nil }
        let total = RouteGeometry.length(points)
        return (max(0, along - Self.reshapeSpan), min(total, along + Self.reshapeSpan))
    }

    /// While dragging: the ends of the stretch being reshaped, for a dashed preview through the finger.
    var dragPreview: [GeoPoint] {
        guard let to = dragTo, let r = reshapeRange else { return [] }
        let cum = RouteGeometry.cumulative(points)
        guard let a = RouteGeometry.point(at: r.from, on: points, cumulative: cum),
              let b = RouteGeometry.point(at: r.to, on: points, cumulative: cum) else { return [] }
        return [a, to, b]
    }

    /// Re-routes the stretch around the node through where it was dropped (on paths with Snap, straight with Freehand).
    func nodeDropped() {
        guard let to = dragTo, let r = reshapeRange else { dragTo = nil; return }
        dragTo = nil
        let head = RouteGeometry.head(points, upTo: r.from)
        let tail = RouteGeometry.tail(points, from: r.to)
        guard let a = head.last, let b = tail.first else { return }
        remember()
        // Straight through the drop point first; snapping (if on) then replaces just this middle part.
        let atEnd = r.to >= RouteGeometry.length(points) - 1
        let middle = RouteGeometry.resampled(atEnd && RouteGeometry.distance(to, b) > 0 ? [a, to] : [a, to, b], spacing: 5)
        points = head + middle.dropFirst() + (atEnd ? [] : Array(tail.dropFirst()))
        node = to
        nodeAlong = RouteGeometry.length(head) + RouteGeometry.distance(a, to)
        guard mode == .snap else { return }
        let ends = atEnd ? [a, to] : [a, to, b]
        let base = points
        snappingCount += 1
        Task {
            defer { snappingCount -= 1 }
            var snapped = [GeoPoint]()
            for (x, y) in zip(ends, ends.dropFirst()) {
                guard let leg = await Self.walking(from: x, to: y) else {
                    message = "Couldn't find paths there, so that part is kept straight."
                    return
                }
                snapped.append(contentsOf: snapped.isEmpty ? leg : Array(leg.dropFirst()))
            }
            guard points == base, snapped.count > 1 else { return }
            let joined = [a] + snapped + (atEnd ? [] : [b])
            let clean = RouteGeometry.withoutSpurs(RouteGeometry.thinned(joined, spacing: 5))
            points = head + clean.dropFirst() + (atEnd ? [] : Array(tail.dropFirst()))
            // Keep the node on the new line, nearest to where it was dropped.
            if let m = RouteGeometry.match(to, on: points, cumulative: RouteGeometry.cumulative(points)) {
                node = m.point
                nodeAlong = m.along
            }
        }
    }

    /// Cuts the route after the node (toward the end): the node becomes the end.
    func trimAhead() {
        guard let along = nodeAlong else { return }
        remember()
        points = RouteGeometry.head(points, upTo: along)
        node = nil
    }

    /// Cuts the route before the node: the node becomes the start.
    func trimBehind() {
        guard let along = nodeAlong else { return }
        remember()
        points = RouteGeometry.tail(points, from: along)
        node = nil
    }

    // MARK: Fix a section: cut between two points, replace with a straight or drawn line

    /// The first and second spots of a section being fixed (a point and its meters along the route).
    private(set) var fixFrom: (point: GeoPoint, along: Double)?
    private(set) var fixTo: (point: GeoPoint, along: Double)?
    /// The replacement being drawn right now.
    private(set) var fixStroke: [GeoPoint] = []
    /// The section has been cut out: the map shows a gap to draw across (nothing is final until it's joined).
    private(set) var fixCut = false

    var isFixing: Bool { fixFrom != nil }

    /// Starts fixing at the picked node; the next tap on the line picks the other end.
    func beginFix() {
        guard let node, let along = nodeAlong else { return }
        fixFrom = (node, along)
        fixTo = nil
        self.node = nil
    }

    /// Picks the other end of the section, if the tap is on the line.
    func pickFixEnd(near p: GeoPoint, tolerance: Double) {
        guard !fixCut else { return }   // once cut, the gap's ends stay put until it's joined or cancelled
        guard let m = RouteGeometry.match(p, on: points, cumulative: RouteGeometry.cumulative(points)), m.offset <= tolerance,
              let from = fixFrom, abs(m.along - from.along) > 5 else { return }
        fixTo = (m.point, m.along)
    }

    /// The route either side of the section, while it's cut out.
    var cutPieces: (head: [GeoPoint], tail: [GeoPoint])? {
        guard let a = fixFrom?.along, let b = fixTo?.along else { return nil }
        return (RouteGeometry.head(points, upTo: min(a, b)), RouteGeometry.tail(points, from: max(a, b)))
    }

    /// Deletes the orange stretch from view, leaving a gap; draw across it or join it straight to finish.
    func cutFix() {
        guard fixTo != nil else { return }
        fixCut = true
    }

    /// The stretch that will be cut out, for highlighting.
    var fixSection: [GeoPoint] {
        guard let a = fixFrom?.along, let b = fixTo?.along else { return [] }
        let lo = min(a, b), hi = max(a, b)
        return RouteGeometry.tail(RouteGeometry.head(points, upTo: hi), from: lo)
    }

    /// Replaces the section with a straight line, or with `drawn` when given. Never snapped: snapping is what
    /// usually got this stretch wrong.
    func applyFix(drawn: [GeoPoint]? = nil) {
        guard let a = fixFrom?.along, let b = fixTo?.along else { return }
        remember()
        points = RouteGeometry.splice(points, from: a, to: b, with: drawn)
        cancelFix()
    }

    func cancelFix() {
        fixFrom = nil
        fixTo = nil
        fixStroke = []
        fixCut = false
    }

    // MARK: Clean up

    /// Removes small loops and out-and-back jaunts (RouteGeometry.cleanedUp) and says what changed. Undo puts them back.
    func cleanUp() {
        guard points.count > 3 else { return }
        node = nil
        cancelFix()
        let before = RouteGeometry.length(points)
        let cleaned = RouteGeometry.cleanedUp(points)
        let saved = before - RouteGeometry.length(cleaned)
        guard saved >= 5 else {
            message = "Nothing to clean up: no small loops or jaunts found."
            return
        }
        remember()
        points = cleaned
        message = "Removed loops and jaunts: \(RouteFormat.shortDistance(saved)) shorter. Undo puts them back."
    }

    func fixStrokeChanged(_ p: GeoPoint) {
        if let last = fixStroke.last, RouteGeometry.distance(last, p) < 3 { return }
        fixStroke.append(p)
    }

    /// A finished replacement stroke goes straight in; a tap (no line) is ignored.
    func fixStrokeEnded() {
        let drawn = RouteGeometry.thinned(fixStroke, spacing: 5)
        fixStroke = []
        guard drawn.count > 1 else { return }
        applyFix(drawn: drawn)
    }

    // MARK: Snapping

    /// Adds a stretch at the end; with snap on it's replaced by walking directions through points about every 250 m of it.
    private func append(_ line: [GeoPoint]) {
        remember()
        let offset = points.isEmpty ? 0 : points.count - 1
        points += points.isEmpty ? line : Array(line.dropFirst())
        guard mode == .snap else { return }
        let waypoints = Self.waypoints(line)
        snappingCount += 1
        Task {
            defer { snappingCount -= 1 }
            var snapped = [GeoPoint]()
            for (a, b) in zip(waypoints, waypoints.dropFirst()) {
                guard let leg = await Self.walking(from: a, to: b) else {
                    message = "Couldn't find paths for part of that stretch, so it's kept as drawn."
                    return
                }
                snapped.append(contentsOf: snapped.isEmpty ? leg : Array(leg.dropFirst()))
            }
            // Only replace the stretch if it's still there and unchanged (no undo or edit meanwhile).
            let range = offset..<(offset + line.count)
            guard snapped.count > 1, range.upperBound <= points.count, Array(points[range]) == line else { return }
            // Keep the joint exact so the line stays connected.
            snapped.insert(line[0], at: 0)
            let clean = RouteGeometry.withoutSpurs(RouteGeometry.thinned(snapped, spacing: 5))
            points.replaceSubrange(range, with: clean)
        }
    }

    static func waypoints(_ line: [GeoPoint]) -> [GeoPoint] {
        let length = RouteGeometry.length(line)
        let spacing = max(150, length / max(1, (length / 250).rounded()))
        return RouteGeometry.resampled(line, spacing: spacing)
    }

    static func walking(from a: GeoPoint, to b: GeoPoint) async -> [GeoPoint]? {
        if RouteGeometry.distance(a, b) < 15 { return [a, b] }
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: a.lat, longitude: a.lon), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: b.lat, longitude: b.lon), address: nil)
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first else { return nil }
        let poly = route.polyline
        var coords = [CLLocationCoordinate2D](repeating: .init(), count: poly.pointCount)
        poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
        // Only the path itself: the waypoints usually sit off it, and joining them adds stubs.
        return coords.map(GeoPoint.init)
    }
}

struct RoutePlannerView: View {
    @Environment(RouteStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// The route being edited, or nil for a new one.
    let existing: SavedRoute?

    @State private var draft: RouteDraft
    @State private var drawing = false
    /// Drawing the replacement for a section being fixed (one finger draws it; two fingers still move the map).
    @State private var fixDrawing = false
    @State private var cameraTick = 0
    @State private var camera: MapCameraPosition
    @State private var style: MapStyleChoice = .standard
    @State private var search = ""
    @State private var showSave = false
    @State private var confirmClear = false
    @State private var name = ""
    @State private var location = CLLocationManager()

    init(existing: SavedRoute? = nil) {
        self.existing = existing
        _draft = State(initialValue: RouteDraft(existing: existing?.points))
        if let pts = existing?.points, !pts.isEmpty {
            _camera = State(initialValue: .rect(Self.rect(pts)))
        } else {
            _camera = State(initialValue: .userLocation(fallback: .automatic))
        }
        _name = State(initialValue: existing?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $camera) {
                    if draft.fixCut, let pieces = draft.cutPieces {
                        // The stretch is cut out: show the gap to draw across.
                        ForEach(Array([pieces.head, pieces.tail].enumerated()), id: \.offset) { _, piece in
                            if piece.count > 1 {
                                MapPolyline(coordinates: piece.map(\.coordinate))
                                    .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            }
                        }
                    } else if draft.points.count > 1 {
                        MapPolyline(coordinates: draft.points.map(\.coordinate))
                            .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    if !draft.fixCut, draft.fixSection.count > 1 {
                        MapPolyline(coordinates: draft.fixSection.map(\.coordinate))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    }
                    if draft.fixStroke.count > 1 {
                        MapPolyline(coordinates: draft.fixStroke.map(\.coordinate))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [6, 6]))
                    }
                    ForEach(Array([draft.fixFrom?.point, draft.fixTo?.point].compactMap { $0 }.enumerated()), id: \.offset) { _, p in
                        Annotation("", coordinate: p.coordinate) {
                            Circle().fill(.white).stroke(.orange, lineWidth: 4).frame(width: 18, height: 18)
                        }
                    }
                    if draft.stroke.count > 1 {
                        MapPolyline(coordinates: draft.stroke.map(\.coordinate))
                            .stroke(.blue.opacity(0.6), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [6, 6]))
                    }
                    if let s = draft.start {
                        Annotation("Start", coordinate: s.coordinate) { Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 14, height: 14) }
                    }
                    if draft.dragPreview.count > 1 {
                        MapPolyline(coordinates: draft.dragPreview.map(\.coordinate))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [8, 6]))
                    }
                    if let e = draft.end {
                        Annotation("End", coordinate: e.coordinate) { Circle().fill(.red).stroke(.white, lineWidth: 2).frame(width: 12, height: 12) }
                    }
                    UserAnnotation()
                }
                .mapStyle(style.mapStyle)
                .onMapCameraChange(frequency: .continuous) { cameraTick &+= 1 }
                .gesture(OneFingerDraw(enabled: drawing || fixDrawing) { spot in
                    guard let c = proxy.convert(spot, from: .global) else { return }
                    if fixDrawing { draft.fixStrokeChanged(GeoPoint(c)) } else { draft.strokeChanged(GeoPoint(c)) }
                } ended: {
                    if fixDrawing {
                        draft.fixStrokeEnded()
                        if !draft.isFixing { fixDrawing = false }
                    } else {
                        draft.strokeEnded()
                    }
                })
                .onTapGesture(coordinateSpace: .global) { spot in
                    guard let c = proxy.convert(spot, from: .global) else { return }
                    if drawing {
                        // A tap with nothing drawn yet sets the start point.
                        if draft.points.isEmpty {
                            draft.strokeChanged(GeoPoint(c))
                            draft.strokeEnded()
                        }
                        return
                    }
                    // About 30 points of finger slop, in meters at this zoom.
                    let side = proxy.convert(CGPoint(x: spot.x + 30, y: spot.y), from: .global)
                    let slop = side.map { RouteGeometry.distance(GeoPoint(c), GeoPoint($0)) } ?? 30
                    if draft.isFixing {
                        if !fixDrawing { draft.pickFixEnd(near: GeoPoint(c), tolerance: slop) }
                    } else {
                        draft.pick(near: GeoPoint(c), tolerance: slop)
                    }
                }
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                    MapScaleView()
                }
                .overlay {
                    if !drawing, let node = draft.node {
                        nodeHandle(node, proxy: proxy)
                    }
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .safeAreaInset(edge: .top) { distanceBar }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationTitle(existing == nil ? "New Route" : "Edit Route")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Jump to a place")
            .onSubmit(of: .search) { Task { await jump(to: search) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { showSave = true }
                        .disabled(draft.points.count < 2 || draft.isSnapping || draft.isFixing)
                }
            }
            .alert("Save Route", isPresented: $showSave) {
                TextField("Name", text: $name)
                Button("Save") { save() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(RouteFormat.miles(draft.distance))
            }
            .confirmationDialog("Clear the whole route?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { draft.clear() }
            }
            .task {
                location.requestWhenInUseAuthorization()
                guard existing == nil else { return }
                // Start about 2 km across, centered on Kel, once a position is known (up to 5 s).
                for _ in 0..<20 {
                    if let here = location.location {
                        camera = .region(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
    }

    /// The picked spot on the line: drag it to steer the route there.
    private func nodeHandle(_ node: GeoPoint, proxy: MapProxy) -> some View {
        let _ = cameraTick
        let spot = draft.dragTo.flatMap { proxy.convert($0.coordinate, to: .global) }
            ?? proxy.convert(node.coordinate, to: .global)
        return GeometryReader { geo in
            if let spot {
                Circle()
                    .fill(.white)
                    .stroke(.blue, lineWidth: 4)
                    .frame(width: 26, height: 26)
                    .shadow(radius: 2)
                    .frame(width: 60, height: 60)
                    .contentShape(Circle())
                    .position(x: spot.x - geo.frame(in: .global).minX, y: spot.y - geo.frame(in: .global).minY)
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { v in
                                if let c = proxy.convert(v.location, from: .global) { draft.nodeDragged(to: GeoPoint(c)) }
                            }
                            .onEnded { _ in draft.nodeDropped() }
                    )
                    .accessibilityLabel("Route point. Drag to move the route here.")
            }
        }
    }

    private var distanceBar: some View {
        HStack {
            Text(RouteFormat.miles(draft.distance))
                .font(.title2.monospacedDigit().bold())
                .contentTransition(.numericText())
            if draft.isSnapping { ProgressView().padding(.leading, 4) }
            Spacer()
            Picker("Map", selection: $style) {
                ForEach(MapStyleChoice.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.menu)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) {
            if let message = draft.message {
                Text(message)
                    .font(.footnote)
                    .padding(8)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .offset(y: 44)
                    .onTapGesture { draft.message = nil }
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(4))
                        draft.message = nil
                    }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Mode", selection: $draft.mode) {
                    ForEach(RouteDraft.DrawMode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $drawing.animation()) { Label("Draw", systemImage: "hand.draw") }
                    .toggleStyle(.button)
                    .disabled(draft.isFixing)
                    .help("On: one finger draws. Off: move and zoom the map.")
            }
            if draft.node != nil && !drawing {
                HStack {
                    Button("Trim Ahead", systemImage: "scissors") { draft.trimAhead() }
                        .buttonStyle(.borderedProminent)
                    Button("Trim Behind", systemImage: "scissors") { draft.trimBehind() }
                        .buttonStyle(.bordered)
                    Button("Fix Section", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { draft.beginFix() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Done") { draft.node = nil }
                }
                .font(.subheadline)
                .labelStyle(.titleOnly)
            }
            if draft.isFixing {
                HStack {
                    if draft.fixCut {
                        Toggle(isOn: $fixDrawing) { Label("Draw", systemImage: "hand.draw") }
                            .toggleStyle(.button)
                        Button("Join Straight", systemImage: "line.diagonal") { draft.applyFix() }
                            .buttonStyle(.bordered)
                            .disabled(fixDrawing)
                    } else if draft.fixTo != nil {
                        Button("Cut", systemImage: "scissors") {
                            draft.cutFix()
                            fixDrawing = true
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Straight Line", systemImage: "line.diagonal") { draft.applyFix() }
                            .buttonStyle(.bordered)
                            .disabled(fixDrawing)
                        Toggle(isOn: $fixDrawing) { Label("Draw It", systemImage: "hand.draw") }
                            .toggleStyle(.button)
                    } else {
                        Text("Tap the other end on the line").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") {
                        fixDrawing = false
                        draft.cancelFix()
                    }
                }
                .font(.subheadline)
                .labelStyle(.titleOnly)
            }
            HStack {
                Button("Undo", systemImage: "arrow.uturn.backward") { draft.undo() }
                    .disabled(!draft.canUndo)
                Spacer()
                Button("Close Loop", systemImage: "arrow.triangle.2.circlepath") { draft.closeLoop() }
                    .disabled(draft.points.count < 2)
                Spacer()
                Button("Out & Back", systemImage: "arrow.left.arrow.right") { draft.outAndBack() }
                    .disabled(draft.points.count < 2)
                Spacer()
                Button("Clean Up", systemImage: "wand.and.stars") { draft.cleanUp() }
                    .disabled(draft.points.count < 4 || draft.isSnapping || draft.isFixing)
                    .accessibilityHint("Removes small loops and out-and-back jaunts")
                Spacer()
                Button("Clear", systemImage: "trash", role: .destructive) { confirmClear = true }
                    .disabled(draft.points.isEmpty)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.bar)
    }

    private var hint: String {
        if draft.isFixing {
            if draft.fixTo == nil { return "Tap a second point on the line. The stretch between the two points is cut out." }
            if draft.fixCut { return "The stretch is cut. Draw across the gap from one orange point to the other (two fingers move the map), or Join Straight. Cancel puts it back." }
            if fixDrawing { return "Draw the new line from one orange point to the other with one finger; two fingers move the map." }
            return "Cut removes the orange stretch so you can draw the right path across the gap. Straight Line joins the two points directly."
        }
        if drawing { return "One finger draws; two fingers move, zoom and turn the map. Turn Draw off to tap the line and edit it." }
        if draft.node != nil { return "Drag the point to steer the route through there, trim the route at it, or Fix Section to cut out a stretch from here to a second point." }
        if draft.points.count > 1 { return "Move and zoom the map. Tap the line to pick a point to drag, trim or fix a section. Clean Up (wand) removes small loops and jaunts. Turn Draw on to add more." }
        return "Move and zoom the map to where you'll run, then turn Draw on."
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let routeName = trimmed.isEmpty ? "Route " + Date().formatted(.dateTime.month(.abbreviated).day()) : String(trimmed.prefix(80))
        var route = SavedRoute(name: routeName, mode: draft.mode == .snap ? .snapped : .freehand, points: draft.points)
        if let existing {
            route.id = existing.id
            route.created = existing.created
        }
        store.save(route)
        dismiss()
    }

    private func jump(to query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            draft.message = "No place found for \u{201C}\(q)\u{201D}."
            return
        }
        withAnimation {
            camera = .region(MKCoordinateRegion(center: item.location.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))
        }
        drawing = false
    }

    static func rect(_ pts: [GeoPoint]) -> MKMapRect {
        let r = pts.map { MKMapPoint($0.coordinate) }.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: .init(width: 1, height: 1))) }
        return r.insetBy(dx: -r.width * 0.2 - 200, dy: -r.height * 0.2 - 200)
    }
}

/// One finger draws on the map; two fingers go to the map (move, zoom, turn). The map's own one-finger pan waits
/// for this to fail, which it does as soon as a second finger lands.
struct OneFingerDraw: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var changed: (CGPoint) -> Void
    var ended: () -> Void

    final class Recognizer: UIPanGestureRecognizer {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            if (event.allTouches?.count ?? touches.count) > 1 {
                state = state == .possible ? .failed : .cancelled
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let g = Recognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: Recognizer, context: Context) {
        g.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ g: Recognizer, context: Context) {
        let here = context.converter.location(in: .global)
        switch g.state {
        case .began:
            // The pan starts after a few points of movement: begin the stroke where the finger first touched.
            let moved = g.translation(in: g.view)
            changed(CGPoint(x: here.x - moved.x, y: here.y - moved.y))
            changed(here)
        case .changed:
            changed(here)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }
}

enum MapStyleChoice: String, CaseIterable {
    case standard = "Standard", hybrid = "Hybrid", satellite = "Satellite"

    var mapStyle: MapStyle {
        switch self {
        case .standard: .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
        case .hybrid: .hybrid(elevation: .realistic)
        case .satellite: .imagery(elevation: .realistic)
        }
    }
}
#endif
