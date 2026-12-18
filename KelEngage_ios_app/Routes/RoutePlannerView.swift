#if os(iOS)
import SwiftUI
import MapKit
import CoreLocation

/// The route being drawn: a list of stretches (one per finger stroke or button), each starting where the last ended.
@Observable final class RouteDraft {
    enum DrawMode: String, CaseIterable { case freehand = "Freehand", snap = "Snap to paths" }

    private(set) var stretches: [[GeoPoint]] = []
    /// The stroke under the finger right now.
    private(set) var stroke: [GeoPoint] = []
    var mode: DrawMode = .snap
    private(set) var snappingCount = 0
    var message: String?

    var isSnapping: Bool { snappingCount > 0 }
    var start: GeoPoint? { stretches.first?.first ?? stroke.first }
    var end: GeoPoint? { stretches.last?.last }

    /// The whole route as one line (stretch joints not repeated).
    var points: [GeoPoint] {
        var out = [GeoPoint]()
        for s in stretches {
            out.append(contentsOf: out.isEmpty ? s : Array(s.drop(while: { $0 == out.last })))
        }
        return out
    }

    var distance: Double { RouteGeometry.length(points) + RouteGeometry.length(stroke) }

    init(existing: [GeoPoint]? = nil) {
        if let existing, existing.count > 1 { stretches = [existing] }
    }

    // MARK: Drawing

    func strokeChanged(_ p: GeoPoint) {
        if stroke.isEmpty {
            // A new stroke continues from the route's end, wherever the finger lands.
            stroke = [end ?? p]
            if end != nil { stroke.append(p) }
            return
        }
        if let last = stroke.last, RouteGeometry.distance(last, p) >= 3 { stroke.append(p) }
    }

    func strokeEnded() {
        let drawn = RouteGeometry.thinned(stroke, spacing: 5)
        stroke = []
        guard drawn.count > 1 else {
            // A tap with nothing drawn yet sets the start point.
            if stretches.isEmpty, let p = drawn.first { stretches = [[p]] }
            return
        }
        add(drawn, snap: mode == .snap)
    }

    func undo() {
        guard !stretches.isEmpty else { return }
        stretches.removeLast()
    }

    func clear() {
        stretches = []
        stroke = []
    }

    func closeLoop() {
        guard let s = start, let e = end, RouteGeometry.distance(s, e) > 10 else { return }
        add(RouteGeometry.resampled([e, s], spacing: 5), snap: mode == .snap)
    }

    func outAndBack() {
        let pts = points
        guard pts.count > 1 else { return }
        stretches.append(Array(pts.reversed()))
    }

    // MARK: Snapping

    /// Adds a stretch; with snap on it's replaced by walking directions through points about every 250 m of it.
    private func add(_ line: [GeoPoint], snap: Bool) {
        let index = stretches.count
        stretches.append(line)
        guard snap else { return }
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
            // Only replace the stretch if it's still there and unchanged (no undo meanwhile).
            guard index < stretches.count, stretches[index] == line, snapped.count > 1 else { return }
            // Keep the joint exact so stretches stay connected.
            snapped.insert(line[0], at: 0)
            stretches[index] = RouteGeometry.withoutSpurs(RouteGeometry.thinned(snapped, spacing: 5))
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
    @State private var drawing = true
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
                Map(position: $camera, interactionModes: drawing ? [] : .all) {
                    if draft.points.count > 1 {
                        MapPolyline(coordinates: draft.points.map(\.coordinate))
                            .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    if draft.stroke.count > 1 {
                        MapPolyline(coordinates: draft.stroke.map(\.coordinate))
                            .stroke(.blue.opacity(0.6), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [6, 6]))
                    }
                    if let s = draft.start {
                        Annotation("Start", coordinate: s.coordinate) { Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 14, height: 14) }
                    }
                    if let e = draft.end, draft.points.count > 1 {
                        Annotation("End", coordinate: e.coordinate) { Circle().fill(.red).stroke(.white, lineWidth: 2).frame(width: 12, height: 12) }
                    }
                    UserAnnotation()
                }
                .mapStyle(style.mapStyle)
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                    MapScaleView()
                }
                .overlay {
                    if drawing {
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                    .onChanged { v in
                                        if let c = proxy.convert(v.location, from: .local) { draft.strokeChanged(GeoPoint(c)) }
                                    }
                                    .onEnded { _ in draft.strokeEnded() }
                            )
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
                        .disabled(draft.points.count < 2 || draft.isSnapping)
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
                Toggle(isOn: $drawing) { Label("Draw", systemImage: "hand.draw") }
                    .toggleStyle(.button)
                    .help("On: one finger draws. Off: move and zoom the map.")
            }
            HStack {
                Button("Undo", systemImage: "arrow.uturn.backward") { draft.undo() }
                    .disabled(draft.stretches.isEmpty)
                Spacer()
                Button("Close Loop", systemImage: "arrow.triangle.2.circlepath") { draft.closeLoop() }
                    .disabled(draft.points.count < 2)
                Spacer()
                Button("Out & Back", systemImage: "arrow.left.arrow.right") { draft.outAndBack() }
                    .disabled(draft.points.count < 2)
                Spacer()
                Button("Clear", systemImage: "trash", role: .destructive) { confirmClear = true }
                    .disabled(draft.stretches.isEmpty)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            Text(drawing ? "Trace the route with one finger. Turn Draw off to move or zoom the map." : "Move and zoom the map, then turn Draw on.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.bar)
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
