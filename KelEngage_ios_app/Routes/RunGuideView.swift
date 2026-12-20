#if os(iOS)
import SwiftUI
import MapKit

/// Run mode: the map follows Kel along the route, with distance done and left, time and pace.
struct RunGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var guide: RunGuide
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var confirmEnd = false

    init(route: SavedRoute) {
        _guide = State(initialValue: RunGuide(route: route))
    }

    var body: some View {
        NavigationStack {
            Group {
                if guide.status == .ended { summary } else { runMap }
            }
            .navigationTitle(guide.route.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if guide.status == .ready || guide.status == .ended {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                }
            }
            .confirmationDialog("End this run?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End Run", role: .destructive) { guide.end() }
            }
        }
        .interactiveDismissDisabled(guide.status == .running || guide.status == .paused)
    }

    // MARK: Running

    private var runMap: some View {
        Map(position: $camera) {
            let split = guide.split
            // Kel's GPS trail sits under the route, so it shows only where he left it.
            if guide.trace.count > 1 {
                MapPolyline(coordinates: guide.trace.map(\.coordinate))
                    .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            // The whole route stays on the map: dotted blue ahead, filling in solid blue as Kel covers it.
            if split.left.count > 1 {
                MapPolyline(coordinates: split.left.map(\.coordinate))
                    .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: split.left.map(\.coordinate))
                    .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [2, 9]))
            }
            if split.done.count > 1 {
                MapPolyline(coordinates: split.done.map(\.coordinate))
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: split.done.map(\.coordinate))
                    .stroke(.blue, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if let s = guide.route.points.first {
                Annotation("Start", coordinate: s.coordinate) { Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 14, height: 14) }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .safeAreaInset(edge: .top) { banner }
        .safeAreaInset(edge: .bottom) { panel }
    }

    @ViewBuilder private var banner: some View {
        if guide.authorization == .denied || guide.authorization == .restricted {
            BannerView(text: "Location is off for Kel Engage. Turn it on in Settings › Privacy & Security › Location Services.", color: .red)
        } else if guide.isOffRoute {
            BannerView(text: "Off route. " + guide.offRouteHint, color: .red, systemImage: "exclamationmark.triangle.fill")
        } else if guide.finished {
            BannerView(text: "Route complete.", color: .green, systemImage: "flag.checkered")
        } else if let next = guide.nextTurn, next.meters < 400 {
            BannerView(
                text: "\(RunGuide.turnText(next.turn.angle)) in \(RouteFormat.shortDistance(next.meters))",
                color: .blue,
                systemImage: next.turn.angle > 0 ? "arrow.turn.up.right" : "arrow.turn.up.left"
            )
        } else if guide.status == .ready {
            BannerView(text: "Start when you're at the route. It keeps guiding with the screen locked.", color: .blue, systemImage: "location.fill")
        }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Stat(label: "Done", value: RouteFormat.miles(guide.done))
                        Stat(label: "Left", value: RouteFormat.miles(guide.left))
                    }
                    GridRow {
                        Stat(label: "Time", value: RouteFormat.clock(guide.elapsed(at: context.date)))
                        Stat(label: "Pace", value: RouteFormat.pace(seconds: guide.elapsed(at: context.date), meters: guide.gpsDistance))
                    }
                }
            }
            HStack(spacing: 12) {
                switch guide.status {
                case .ready:
                    Button {
                        guide.start()
                        withAnimation { camera = .userLocation(followsHeading: true, fallback: .automatic) }
                    } label: { Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(.green)
                case .running:
                    Button { guide.pause() } label: { Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button(role: .destructive) { confirmEnd = true } label: { Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                case .paused:
                    Button { guide.resume() } label: { Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(.green)
                    Button(role: .destructive) { confirmEnd = true } label: { Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                case .ended:
                    EmptyView()
                }
            }
            .controlSize(.large)
        }
        .padding()
        .background(.bar)
    }

    // MARK: Summary

    private var summary: some View {
        List {
            Section {
                Map(initialPosition: .rect(RoutePlannerView.rect(guide.route.points + guide.trace)), interactionModes: .all) {
                    MapPolyline(coordinates: guide.route.points.map(\.coordinate))
                        .stroke(.blue.opacity(0.5), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    if guide.trace.count > 1 {
                        MapPolyline(coordinates: guide.trace.map(\.coordinate))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(height: 280)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("Blue: the planned route. Orange: where you ran.")
            }
            Section {
                LabeledContent("Planned", value: RouteFormat.miles(guide.total))
                LabeledContent("Ran (GPS)", value: RouteFormat.miles(guide.gpsDistance))
                LabeledContent("Time", value: RouteFormat.clock(guide.elapsed()))
                LabeledContent("Pace", value: RouteFormat.pace(seconds: guide.elapsed(), meters: guide.gpsDistance))
                LabeledContent("Route covered", value: RouteFormat.miles(guide.done))
            } footer: {
                Text("Your Apple Watch workout records the run in Health as usual; Kel Engage doesn't write to Health.")
            }
        }
    }
}

private struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(label.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            Text(value).font(.title2.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity)
    }
}

private struct BannerView: View {
    let text: String
    let color: Color
    var systemImage: String = "info.circle.fill"

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(color.gradient)
    }
}
#endif
