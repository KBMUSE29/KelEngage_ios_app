# RunSync (KelEngage_ios_app)

iPhone app (iOS 27, SwiftUI) that reads Kel's Apple Watch runs from HealthKit — **read only, never writes to Health** —
shows each run's route (MapKit) and heart-rate samples, and uploads runs to Kel Engage.

- `HealthStore.swift` — HealthKit authorization and queries (workouts, routes via `HKWorkoutRouteQueryDescriptor`, heart rate).
- `Run.swift` — plain `Codable` run model: id (workout UUID), start, end, duration, distance (m), avg/max HR,
  route `[t, lat, lon, alt]`, heart-rate samples `[t, bpm]`.
- `KelEngageClient.swift`, `UploadStore.swift` — `POST {companion}/api/runs` (Bearer companion key; JSON, ISO 8601 dates).
  The server upserts by id. Server code: [KBMUSE29/KelEngage](https://github.com/KBMUSE29/KelEngage) `companion/src/runs.ts`.
- `KeychainStore.swift` — the companion key lives only in the iPhone's keychain; it is never in this repo.

## Build

Open `KelEngage_ios_app.xcodeproj` in Xcode 27, pick your team under Signing & Capabilities (HealthKit capability is
already on), select the iPhone and Run. With a free Apple ID the install expires after 7 days; run again to renew.

In the app: gear → Companion URL and key → Upload on a run, or Sync New for all.
