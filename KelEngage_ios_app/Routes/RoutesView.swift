#if os(iOS)
import SwiftUI
import MapKit
import UniformTypeIdentifiers

/// Running › Routes: the saved routes, each with Start, a new one, and GPX import.
struct RoutesList: View {
    @Environment(RouteStore.self) private var store
    @Binding var part: RunningView.Part
    @State private var planning = false
    @State private var importing = false
    @State private var running: SavedRoute?

    var body: some View {
        List {
            RunningPicker(part: $part)
            Section {
                if store.routes.isEmpty {
                    Text("Draw a running route on the map with your finger, or import a GPX file from Strava, Garmin or AllTrails.").foregroundStyle(.secondary)
                }
                ForEach(store.routes) { route in
                    HStack {
                        // Not a value link: Body opens this page by an item destination, where a value link did nothing.
                        NavigationLink { RouteDetailView(id: route.id) } label: { RouteRow(route: route) }
                            .navigationLinkIndicatorVisibility(.hidden)
                        Spacer(minLength: 8)
                        Button("Start") { running = route }.buttonStyle(.borderedProminent).accessibilityLabel("Start \(route.name)")
                    }
                }
            } footer: {
                if !store.routes.isEmpty { Text("Tap a route for its map, or Start to run it now.") }
            }
            Section {
                Button("New Route", systemImage: "plus") { planning = true }
                Button("Import a GPX File", systemImage: "square.and.arrow.down") { importing = true }
            }
        }
        .listSectionSpacing(.compact)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("New Route", systemImage: "plus") { planning = true } } }
        .fullScreenCover(isPresented: $planning) { RoutePlannerView() }
        .fullScreenCover(item: $running) { RunGuideView(route: $0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: GPXFile.types) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                store.lastError = "Couldn't read that file."
                return
            }
            store.importGPX(data, fallbackName: url.deletingPathExtension().lastPathComponent)
        }
        .alert("Routes", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
    }
}

private struct RouteRow: View {
    let route: SavedRoute

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(route.name).font(.headline)
            HStack(spacing: 12) {
                Text(RouteFormat.miles(route.distance))
                Text(route.created, format: .dateTime.month(.abbreviated).day().year())
                if route.mode == .imported { Text("GPX") }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }
}

struct RouteDetailView: View {
    @Environment(RouteStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: SavedRoute.ID

    @State private var running = false
    @State private var editing = false
    @State private var renaming = false
    @State private var confirmDelete = false
    @State private var newName = ""
    @State private var gpxURL: URL?

    private var route: SavedRoute? { store.routes.first { $0.id == id } }

    var body: some View {
        if let route {
            List {
                Section {
                    Map(initialPosition: .rect(RoutePlannerView.rect(route.points))) {
                        MapPolyline(coordinates: route.points.map(\.coordinate))
                            .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        if let s = route.points.first {
                            Annotation("Start", coordinate: s.coordinate) { Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 14, height: 14) }
                        }
                    }
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    LabeledContent("Distance", value: RouteFormat.miles(route.distance))
                    LabeledContent("Turns", value: RouteGeometry.turns(route.points).count.formatted())
                    LabeledContent("Made", value: route.created.formatted(.dateTime.month(.abbreviated).day().year()))
                }
                Section {
                    Button { running = true } label: { Label("Start Run", systemImage: "figure.run") }
                        .font(.headline)
                    Button { editing = true } label: { Label("Edit Route", systemImage: "pencil.and.outline") }
                    Button { newName = route.name; renaming = true } label: { Label("Rename", systemImage: "character.cursor.ibeam") }
                    if let gpxURL {
                        ShareLink(item: gpxURL) { Label("Export GPX", systemImage: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Route", systemImage: "trash") }
                } footer: {
                    Text("During a run it keeps guiding with the screen locked: off route (more than 30 m for 10 s) and before each turn, the phone buzzes with a notification.")
                }
            }
            .navigationTitle(route.name)
            .appPage()
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $running) { RunGuideView(route: route) }
            .fullScreenCover(isPresented: $editing) { RoutePlannerView(existing: route) }
            .alert("Rename Route", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Save") { store.rename(route.id, to: newName) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete \u{201C}\(route.name)\u{201D}? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.delete(route.id)
                    dismiss()
                }
            }
            .task(id: route) { gpxURL = GPXFile.write(route) }
        } else {
            ContentUnavailableView("Route Deleted", systemImage: "trash")
        }
    }
}

enum GPXFile {
    static var types: [UTType] {
        [UTType(filenameExtension: "gpx"), UTType("com.topografix.gpx"), .xml].compactMap { $0 }
    }

    /// Writes the route to a temporary .gpx file for the Share sheet.
    static func write(_ route: SavedRoute) -> URL? {
        let safe = route.name.replacingOccurrences(of: "[^A-Za-z0-9 _-]", with: "", options: .regularExpression)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Route" : safe) + ".gpx")
        do {
            try GPX.document(name: route.name, points: route.points).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
#endif
