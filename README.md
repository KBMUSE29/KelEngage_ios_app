# RunSync (KelEngage_ios_app)

iPhone app (iOS 27, SwiftUI) that reads Kel's Apple Watch runs from HealthKit — **read only, never writes to Health** —
shows each run's route (MapKit) and heart-rate samples, and uploads runs to Kel Engage. Shown on the phone as **Kel Engage**
(since M-1): it is growing into the Kel Engage iPhone app (plan: KBMUSE29/KelEngage docs/apps/IPHONE_PLAN.md).

- `ContentView.swift` — the tab bar: Today, Actions, Mind, Body, Soul (Kel's layout of 2026-12-30), and Running (Runs and
  Routes), opened from Body. Opens on the last tab used (Today at first). `AppPage.swift` gives every page Settings and the
  + list, which has Feedback.
- `Today/` — the Basic Logger (F-006, F-007). Reads the lists Kel Engage last pushed and posts changes to the Companion's
  inbox; Kel Engage applies them when it is next open:
  - `TodayStore.swift` — cached lists, the offline queue (5 s → 15 min backoff, Cancel), calories including scanned food
    still on the way. Lists from an earlier day never show as today's.
  - `TodayView.swift`, `LogSheets.swift` — the briefing, calories, Do Today, overdue follow-ups; Log Food and the
    other logging sheets.
  - `ScanFoodView.swift`, `Food.swift` — the built-in scanner (EAN-13, EAN-8, UPC-A, UPC-E) or typed digits →
    `GET /api/food/<digits>` → servings → Log (`scanned_food`, saved without a Confirm, D-7).
- `Store/` — the shared store, read and saved to since S-4 (KelEngage IPHONE_PLAN §9, F-015, F-017; H-20261223-1):
  - `StoreCopy.swift` — the phone's copy of Kel's documents: `GET /api/store/changes?since=` from 0 pages through all of
    them, then from `seq` it catches up (one small request when nothing changed). Kept in Application Support, readable
    after the first unlock, out of iCloud backup; deleted at once on 401/403 (Full data off or the phone revoked); read
    again from 0 on 409 `reload`. Only a paired device token asks; Soul is left to its own card channel.
  - `Rules.swift`, `derive-actions.js` — Engage web's rules (`engage-rules.js`) in JavaScriptCore, so the lists match the
    web app's. One context, made once; the state goes in as JSON text once per change. Never in widgets.
  - `ActionsViews.swift` — the Actions page: to-dos (soonest due first, five until Show All, with filters), Next Action,
    projects and waiting, with search over all of them.
  - `derive-tasks.js`, `TaskSaves.swift` — changing tasks, checklists, Next Action, projects, briefing items, targets and
    streaks (build 26). The rules work out every op; an edit carries the form as it opened, so nothing newer is overwritten.
    Screens: `TaskEditViews.swift`, `ProjectEditViews.swift`, `HistoryView.swift`, `TargetsSheet.swift`.
  - `Rules/` — **not committed** (KelEngage is private): `scripts/rules-bundle.sh` makes it from
    `~/Documents/repos/KelEngage` (`node tools/ios-rules.js`). Run it before building; without it the screens say the
    rules are missing. The tests replay `engage-rules-vectors.json`, Engage web's made-up calls, in JavaScriptCore.
- `Apple/` — Apple Calendar, Reminders and notifications (F-008, F-013), each off until turned on in Settings:
  - `AppSync.swift` — runs it all when the app opens, when Calendar or Reminders change, and in the background
    (`com.lucidape.kelengage.refresh`).
  - `AppleCalendarStore.swift` — EventKit: the calendar copy (default calendar unless Kel picks others; needs the phone
    paired with a code), events Kel Engage asks for, and the Kel Engage reminders list.
  - `ReminderPlan.swift`, `NoticePlan.swift`, `CalendarMirror.swift`, `Days.swift` — the rules, plain and tested.
  - `NotificationScheduler.swift` — local notifications; birthdays from Contacts never leave the phone.
- `Now/` — the Now card, Tonight, the hold menu, Search, What Fits, Patterns, the race goal, Nudge, the focus timer and the
  notification buttons; the rules are in `Store/derive-now.js`. Not Now, tomorrow's first thing and Close the Day stay on this iPhone.
- `Apple/SoulCardSync.swift` — fetches the Soul widget's card (`GET /api/soul-card`, needs the iPhone paired and its Soul
  widget switch on, on the work page) into the App Group for the widget.
- `Routes/RouteUpload.swift`, `Routes/RunLiveActivity.swift` — saved routes go to the Companion (`POST /api/routes`,
  queued while offline) for Kel Engage's Trends › Planned routes; the run guide's Live Activity (Lock Screen and
  Dynamic Island: distance run, time, next turn, Off route).
- `../KelEngageWidgets/` — widget extension (`KelEngageWidgetsExtension`, iPhone only): the Soul widget (small, medium,
  Lock Screen), the Today widget, and the run and focus timer Live Activities. `../PhoneShared/` compiles into both the app and this extension.
- `../TestFlight/WhatToTest.en-US.txt` — the note TestFlight shows; paste it into App Store Connect with each Mac upload.
- `../Shared/` — the Companion's models and client, used by the iPhone and watch apps (watchOS 10 APIs only).
- `../KelEngageTests/` — iPhone unit tests (scheme `KelEngage_ios_app`, any iPhone simulator).
- `Routes/` — route planner and run guide (F-014 Phase 1, all on the phone, nothing to the Companion or Health):
  - `RouteGeometry.swift` — distances, matching a GPS fix to the route, turn finding (40 m headings, jogs merged),
    dead-end spur removal, GPX read/write. Plain Foundation, so it can be checked with `swiftc` on a Mac.
  - `RoutePlannerView.swift` — draw with a finger on Apple Maps (Freehand, or Snap to paths with `MKDirections`
    walking directions every ~250 m), live distance, Undo, Close Loop, Out & Back, Clear, jump to a place. Opens
    with Draw off; with Draw on one finger draws and two fingers move/zoom/turn the map (`OneFingerDraw`). Draw off: tap
    the line for a point you can drag to steer the route (re-snaps 200 m each side) or trim at.
  - `RouteStore.swift` — saved routes as JSON in Application Support (`routes.json`); GPX import.
  - `RoutesView.swift` — list, detail (Start Run, Edit, Rename, Export GPX, Delete).
  - `RunGuide.swift`, `RunGuideView.swift` — run mode: background location (`UIBackgroundModes` location in
    `Info.plist`), distance run/time/pace, off route (> 30 m for 10 s, once each time) and turn cues (35 m before
    turns over 45°) as a haptic in the app, sent straight to the Watch while it's open (`WatchLink.send`, `RunCueNote`), and a local
    notification when locked. `RouteFollower.swift` finds the place for the turns, also where a route uses a street twice; summary at the end.

- `HealthStore.swift` — HealthKit authorization and queries (workouts, routes via `HKWorkoutRouteQueryDescriptor`, heart rate).
- `Run.swift` — plain `Codable` run model: id (workout UUID), start, end, duration, distance (m), avg/max HR,
  route `[t, lat, lon, alt]`, heart-rate samples `[t, bpm]`.
- `HeartRateZones.swift` — five zones by heart rate reserve, as the Apple Watch works them out (Settings: resting 58 and
  maximum 178, copied from the Watch app › Workout › Heart Rate; zones start 129, 141, 153, 165): the run's map route is
  colored by zone, with a heart-rate chart (minutes × bpm) and time in each zone on the run's screen.
- `RunMapSnapshot.swift` — draws the route on an Apple Maps snapshot (780×520 px JPEG, ~100 KB), colored by zone; sent
  as `mapImage` (data URI) with `zoneMaxHeartRate`, `zoneRestingHeartRate` and `zoneLowerBounds` on each upload, since the Kel Engage artifact can't load map tiles.
  No map (no route, snapshot failed) never blocks an upload.
- `KelEngageClient.swift`, `UploadStore.swift` — `POST {companion}/api/runs` (Bearer companion key; JSON, ISO 8601 dates).
  The server upserts by id. Server code: [KBMUSE29/KelEngage](https://github.com/KBMUSE29/KelEngage) `companion/src/runs.ts`.
- `KeychainStore.swift` — the companion key lives only in the iPhone's keychain; it is never in this repo.

## Lists: order, priority and export

- **Order and priority** (`Store/ListOrder.swift`; rules in `derive-tasks.js` and `derive-meals.js`): a row is dragged with touch and hold
  (`.draggable(…)`, `ListMove`), shown at once (`DraggedOrder`) and saved with Undo. `priority` (`high`, `low` or nothing) is on to-dos and
  groceries; High is always first. A repeating to-do's next copy is made without it, so `KEPhone.priority` reads the copy it came from.
- **Export Everything** (`Store/ExportAll.swift`, in Settings): the store copy as `Everything.json` and a CSV a list, zipped on the phone.
  There is no import. Keys and pairing are never in it.

## Build

Open `KelEngage_ios_app.xcodeproj` in Xcode 27, pick your team under Signing & Capabilities (HealthKit capability is
already on), select the iPhone and Run. With a free Apple ID the install expires after 7 days; run again to renew.

In the app: Settings → Companion URL and key → Upload on a run, or Sync New for all.

Before building: `scripts/rules-bundle.sh` (the rules for the lists, from the private KelEngage repo).

Testing against a Companion on this Mac with made-up data: in `KelEngage/companion`, `npx wrangler dev --port 8799
--var COMPANION_KEY:<made-up> --var STORE_KEY:<made-up>`; pair from a code (`POST /api/pair`), allow the device
(`PATCH /api/store/devices/<id> {full: true}` with the store key) and write made-up documents with `POST
/api/store/commit`. Debug builds accept `http://127.0.0.1:8799` as the Companion URL; Release builds take https only.

# Kel Engage Watch (target `KelEngageWatch Watch App`)

Standalone watchOS app (deployment target **watchOS 10.0**, for a Series 5) built from
[KelEngage `docs/watch-companion-design.md`](https://github.com/KBMUSE29/KelEngage/blob/main/docs/watch-companion-design.md).
One more client of the Kel Engage Companion: it reads the snapshot the phone app pushes (`GET /api/state`) and posts
change requests to the inbox (`POST /api/inbox` with a `cid`, so retries land once). No new data store.

- **Pair** with the 6-digit code from the work page's **Devices › Pair a device** (`POST /api/pair/claim`); the device token lives
  only in the watch's keychain and can be revoked on the work page.
- **Clock** (`ClockView.swift`, `GearClock.swift`): a dwarven clock in real 3D (SceneKit), the first page unless More › Open on the clock is
  off. The movement is wider than the glass, and tilting the wrist (CoreMotion, `EyeGuess`) looks further in, whichever side the crown is on. The toothed ring turns once a
  minute, its lit tooth is the seconds, and it drives the corner pieces: a gyro opens Now (to-dos left; its star is red when something is
  overdue), a ball of lightning Projects (next actions), a dragon's egg Health (calories left, which it glows with; a runner while there's
  training to do), and a cog in purple fire a meal note. The heart, a red vessel in a silver frame, opens More, as does
  the balance wheel swinging below it; More also says how fast the clock runs. Lightning leaves the
  ball every few beats (`Lightning.swift`). `Gears/poster` stands in until the first frames and while the wrist is down: retake it with
  `-clockDemo -gearPoster -gearTilt 0,0` after changing the scene, and the other pictures with `-gearExport` (`GearPictures.swift`).
  `HeartRate.swift` reads the latest heart rate (read only, never saved or sent) for the red pulse; after 30 minutes without one it stops.
  The movement (`ClockWorks`) stays behind all the pages for good: a Series 5 takes about 10 seconds for the first frame, and a 3D view
  leaving the screen before that freezes the app until it's done. Check the buttons with `-clockDemo -clockSlow` after changing it.
  An app page, since Apple allows no custom watch faces. `_statusBarHidden()` is undocumented: check it on each new watchOS.
- **Dwarven Clock complication** (`KelEngageComplications/ClockComplication.swift`, `ClockEmblem.swift`): a still emblem that always opens the
  app on the clock (`FaceLink` in `ContentView.swift`). No hands on it, since they'd show the wrong time. **Intervals**, in the same file,
  opens straight on the interval timer without loading the clock.
- **Intervals** (`IntervalTimer.swift`, `Shared/Intervals.swift`): a 5-second countdown, then exercise and break for each round. Workouts saved
  on the iPhone (Training › Interval Workouts, `Store/IntervalWorkouts.swift`) come with the lists. One done to the end goes to the iPhone by
  `transferUserInfo`, which logs one entry per exercise (`interval_log` in `derive-activity.js`), once, however often it arrives.
- **Say your sets** (`VoiceWorkout.swift`, `Shared/VoiceSets.swift`; also in the timer with times set on the watch): a tap records one set and
  stops at a quiet moment (`QuietStop`). The iPhone (`Store/VoiceWorkouts.swift`) turns it into text with Apple's dictation on the phone,
  deletes the sound and answers with the words. `KEPhone.spokenSets` (`derive-activity.js`, fixed rules, no AI) makes them rows, which Kel checks
  and saves. The simulator has no microphone or dictation: run the watch with `-voiceClips <folder>` (1.m4a, 2.m4a …) and the iPhone with
  `-voiceTexts "12 squats|10 push-ups"`. Use `.longDictation`: with `.shortDictation` Apple never marks the words final.
- **Now** (week focus, top 3 to-dos with check-off and Undo, + To-do, waiting count), **Projects** (each group's next
  action), **Health** (calories vs target, today's training Done, weight by Digital Crown, meal note, recent meals —
  these wait on the phone's Today for Confirm), **More** (what's on the way with Cancel, Refresh, Unpair; `-server staging` at launch uses staging in a debug build).
- **Run cues** (`RunCueNotification.swift`): the iPhone's run guide notifications (category `runcue`, `Shared/RunCue.swift`)
  are drawn on the watch as one big symbol and a distance, no words, over the Workout app, which keeps recording.
- **From the phone** (`PhoneLink.swift`): the iPhone sends its lists over WatchConnectivity after each refresh
  (`Apple/WatchLink.swift`), so the complication is current; the watch still fetches on its own when the phone is away.
- Cached snapshot and an offline queue (5 s → 15 min backoff) in Application Support; "as of" times show staleness.
- `CompanionContractTests` check decoding against the Companion's own fixture and the request field names.

Pairing needs the Companion's device-token routes (KelEngage branch `feature/device-tokens-on-main`; on staging now).

# Kel Engage Studio

A Mac app for laying out the iPhone, Watch and complication screens: see [DesignStudio](DesignStudio/README.md).

# Xcode Cloud (D-9, F-010)

**Not used for now (Kel, 2026-12-23): TestFlight builds come from the Mac.** The rules (`Store/Rules/`) come from the
private KelEngage repo, which Xcode Cloud can't read, so its builds would ship lists that can't work.
`ci_scripts/ci_post_clone.sh` stops any Xcode Cloud build with that reason, so a workflow that exists can't upload one.

To build for TestFlight on the Mac: `scripts/rules-bundle.sh`, raise `CURRENT_PROJECT_VERSION` for all targets, update
`TestFlight/WhatToTest.en-US.txt`, then archive and upload as described in CLAUDE.md (ask Kel before uploading).

If Xcode Cloud comes back later: a read-only deploy key for KelEngage as a workflow secret, and a `ci_post_clone.sh`
that clones KelEngage with it and runs `scripts/rules-bundle.sh`. The workflow lives in App Store Connect (Xcode ›
Integrate › Manage Workflows).
