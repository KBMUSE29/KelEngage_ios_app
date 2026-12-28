import SwiftUI
import MapKit
import Charts

struct RunDetailView: View {
    let run: Run

    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    @State private var detailed: Run?
    @State private var errorMessage: String?
    @AppStorage(HeartRateZones.storageKey) private var maxHeartRate = HeartRateZones.defaultMaxHeartRate
    @AppStorage(HeartRateZones.restingStorageKey) private var restingHeartRate = HeartRateZones.defaultRestingHeartRate

    private var zones: HeartRateZones { HeartRateZones(restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate) }

    var body: some View {
        List {
            Section {
                map
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
            }

            Section("Summary") {
                LabeledContent("Distance", value: RunFormat.miles(run.distanceMiles))
                LabeledContent("Duration", value: RunFormat.duration(run.duration))
                LabeledContent("Avg Pace", value: RunFormat.pace(run))
                LabeledContent("Avg Heart Rate", value: RunFormat.bpm(run.avgHeartRate))
                LabeledContent("Max Heart Rate", value: RunFormat.bpm(run.maxHeartRate))
            }

            Section {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.secondary)
                } else if let detailed {
                    if detailed.heartRateSamples.isEmpty {
                        Text("No heart-rate samples.").foregroundStyle(.secondary)
                    } else {
                        heartRateChart(detailed.heartRateSamples)
                            .frame(height: 200)
                            .padding(.vertical, 8)
                        zoneTimes(detailed)
                        DisclosureGroup("All \(detailed.heartRateSamples.count) samples") {
                            ForEach(detailed.heartRateSamples, id: \.t) { sample in
                                LabeledContent {
                                    Text(RunFormat.bpm(sample.bpm))
                                } label: {
                                    Text(sample.t, format: .dateTime.hour().minute().second())
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            } header: {
                Text("Heart Rate")
            } footer: {
                Text("Zones as on your Apple Watch: heart rate reserve, resting \(Int(restingHeartRate)) and maximum \(Int(maxHeartRate)) bpm; change them in Settings.")
            }
        }
        .navigationTitle(Text(run.start, format: .dateTime.month().day().year()))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if uploadStore.isUploading(run) {
                    ProgressView()
                } else {
                    Button(
                        uploadStore.isUploaded(run) ? "Upload Again" : "Upload",
                        systemImage: uploadStore.isUploaded(run) ? "checkmark.icloud" : "icloud.and.arrow.up"
                    ) {
                        Task { await uploadStore.upload(run, healthStore: healthStore) }
                    }
                }
            }
        }
        .appPage()
        .task {
            do {
                detailed = try await healthStore.loadDetails(for: run)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var map: some View {
        let coordinates = (detailed?.route ?? []).map {
            CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
        }
        if detailed == nil && errorMessage == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if coordinates.isEmpty {
            ContentUnavailableView("No Route", systemImage: "map", description: Text("This run has no GPS route."))
        } else {
            let segments = zones.segments(route: detailed?.route ?? [], samples: detailed?.heartRateSamples ?? [])
            Map(initialPosition: .automatic) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    MapPolyline(coordinates: segment.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                        .stroke(segment.zone.map(ZoneStyle.color) ?? .blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                if let first = coordinates.first {
                    Marker("Start", systemImage: "flag", coordinate: first).tint(.green)
                }
                if let last = coordinates.last {
                    Marker("End", systemImage: "flag.checkered", coordinate: last).tint(.red)
                }
            }
        }
    }

    private func heartRateChart(_ samples: [Run.HeartRateSample]) -> some View {
        let start = samples.first?.t ?? run.start
        return Chart {
            ForEach(2...5, id: \.self) { zone in
                if let low = zones.range(of: zone).low {
                    RuleMark(y: .value("Zone \(zone)", low))
                        .foregroundStyle(ZoneStyle.color(zone).opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            ForEach(samples, id: \.t) { sample in
                PointMark(
                    x: .value("Minutes", sample.t.timeIntervalSince(start) / 60),
                    y: .value("BPM", sample.bpm)
                )
                .symbolSize(12)
                .foregroundStyle(ZoneStyle.color(zones.zone(for: sample.bpm)))
            }
        }
        .chartXAxisLabel("Minutes")
        .chartYAxisLabel("BPM")
        .chartYScale(domain: .automatic(includesZero: false))
    }

    private func zoneTimes(_ run: Run) -> some View {
        let times = zones.timeInZones(samples: run.heartRateSamples, end: run.end)
        let total = max(times.reduce(0, +), 1)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach((1...5).reversed(), id: \.self) { zone in
                HStack {
                    Circle().fill(ZoneStyle.color(zone)).frame(width: 10, height: 10)
                    Text(zones.label(of: zone)).font(.subheadline)
                    Spacer()
                    Text(RunFormat.duration(times[zone - 1])).font(.subheadline.monospacedDigit())
                    Text("\(Int((times[zone - 1] / total * 100).rounded())) %")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }
}

/// Zone colors, cool to hot.
enum ZoneStyle {
    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: .blue
        case 2: .green
        case 3: .yellow
        case 4: .orange
        default: .red
        }
    }
}
