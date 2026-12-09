import SwiftUI
import MapKit

struct RunDetailView: View {
    let run: Run

    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    @State private var detailed: Run?
    @State private var errorMessage: String?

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
                LabeledContent("Avg Heart Rate", value: RunFormat.bpm(run.avgHeartRate))
                LabeledContent("Max Heart Rate", value: RunFormat.bpm(run.maxHeartRate))
            }

            Section("Heart Rate (\(detailed?.heartRateSamples.count ?? 0) samples)") {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.secondary)
                } else if let detailed {
                    ForEach(detailed.heartRateSamples, id: \.t) { sample in
                        LabeledContent {
                            Text(RunFormat.bpm(sample.bpm))
                        } label: {
                            Text(sample.t, format: .dateTime.hour().minute().second())
                        }
                    }
                } else {
                    ProgressView()
                }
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
            Map(initialPosition: .automatic) {
                MapPolyline(coordinates: coordinates)
                    .stroke(.blue, lineWidth: 4)
                if let first = coordinates.first {
                    Marker("Start", systemImage: "flag", coordinate: first).tint(.green)
                }
                if let last = coordinates.last {
                    Marker("End", systemImage: "flag.checkered", coordinate: last).tint(.red)
                }
            }
        }
    }
}
