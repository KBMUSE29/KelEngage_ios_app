# Working in this repo

Kel's Apple apps for Kel Engage. Read README.md first.

Shared design and status: KBMUSE29/KelEngage docs/apps/DESIGN.md and STATUS.md
(the iPhone plan is docs/apps/IPHONE_PLAN.md). At the start of a session run `git -C ~/Documents/repos/KelEngage pull`
and act on STATUS.md's open handoffs to `ios` and `watch`; follow DESIGN.md › Working together. Statuses live only there.

- **RunSync** (target `KelEngage_ios_app`, iOS 27; shown as **Kel Engage** with a tab bar since M-1, growing into the Kel Engage iPhone app): reads Apple Watch runs from HealthKit (**read only — never writes to Health**),
  uploads each run to the Kel Engage Companion `POST /api/runs`, automatically after a Watch run (HealthKit background delivery).
- **Kel Engage Watch** (target `KelEngageWatch Watch App`, **watchOS 10.0** for Kel's Series 5, `arm64_32`): standalone client of the
  Companion (pairing code → device token, `/api/state`, `/api/inbox` with `cid`), plus WidgetKit complications
  (`KelEngageComplicationsExtension`) fed through the App Group `group.com.lucidape.kelengage`.
- Server side lives in **KBMUSE29/KelEngage** (`~/Documents/repos/KelEngage`): `companion/` is a Cloudflare Worker at
  `https://kel-engage-companion.kellin-bershinsky.workers.dev`. Read that repo's CLAUDE.md and README never-happen list before
  touching it. **A push to its `main` that touches `companion/` deploys to production** — work on a branch, run `npm test` and
  `npm run typecheck`, and ask Kel before merging. Other agents work there too; test-merge against their branches.
  The Kel Engage app itself is a claude.ai artifact: only a claude.ai session with the Artifact tool can publish it, and changing
  its capabilities needs Kel's yes in an attended session.

## Building and installing (paid team LucidApe LLC. G2AZVQUD29 since 2026-12-18)

- Bundle ids: `com.lucidape.kelengage`, `com.lucidape.kelengage.watchkitapp` (+ `.complications`); App Group
  `group.com.lucidape.kelengage`. Development profiles last a year (to 2027-12-22). Build for the phone with
  `xcodebuild … -destination 'id=00008140-0004548A3ED3001C' -allowProvisioningUpdates`, then
  `xcrun devicectl device install app --device 00008140-0004548A3ED3001C <app>`.
- The old free-team app (`com.kellin.RunSync`) was removed from the iPhone 2026-12-21.
- iPhone: "Kel's iPhone" (iPhone 16 Pro Max, iOS 27.2.1, UDID 00008140-0004548A3ED3001C) on USB.
- Watch: "Kellin's Apple Watch" (Series 5, watchOS 10.6.2, UDID 00008006-001A63913662802E). The watch app, shown as **Engage**
  (`com.lucidape.kelengage.watchkitapp`, independent: `WKRunsIndependentlyOfCompanionApp`), is **embedded in the iPhone app**
  (`Watch/`). **To update it:** install the iPhone app over USB, then on the iPhone Watch app → Available Apps → Install
  (iPhone Bluetooth on, watch unlocked nearby). Worked 2026-12-21 with the paid team; it failed on the free team. Avoid
  installing straight from the Mac to the watch: that connection is flaky.
- **A device must be registered with the team** (developer.apple.com › Devices) or its installs are "not trusted". Both are
  registered. After adding a device, make new profiles: move the `com.lucidape.kelengage*` ones out of
  `~/Library/Developer/Xcode/UserData/Provisioning Profiles`, delete the built `.app` in DerivedData, build, and check
  `embedded.mobileprovision` › ProvisionedDevices. "No Accounts" means Kel has to sign in again in Xcode › Settings.
- **TestFlight** (first build, 1.0 (1), uploaded 2026-12-22) comes from this Mac, not Xcode Cloud (Kel, 2026-12-23: it can't
  read the private rules; `ci_scripts/ci_post_clone.sh` stops its builds). Raise `CURRENT_PROJECT_VERSION` for all targets,
  add "New in build N:" to `TestFlight/WhatToTest.en-US.txt`, commit, then run `scripts/testflight.sh` (`--check` uploads nothing):
  it refreshes the rules, archives and uploads with Kel's App Store Connect API key in `~/.appstoreconnect` (never in this repo,
  never printed), so Xcode needs no sign-in. Ask Kel before uploading.
  `NSHealthUpdateUsageDescription` is there only because Apple requires it; the app still asks for read access only.
- Signing broke once after a keychain reset: if `codesign` fails with errSecInternalComponent, check
  `security find-identity -v -p codesigning`; Kel runs `security set-key-partition-list -S apple-tool:,apple:,codesign: -s ~/Library/Keychains/login.keychain-db`
  himself (needs his password). Never delete signing keys without asking.

## Conventions

- SwiftUI, `@Observable`, Swift Testing (`CompanionContractTests` checks the watch against the Companion's real fixture),
  default actor isolation MainActor. Watch code must stay within watchOS 10 APIs.
- `Shared/` compiles into both the iPhone and the watch app: keep it within watchOS 10 and run both test targets
  (`KelEngageTests`, `KelEngageWatch Watch AppTests`) after changing it.
- The screen-tap tests (`TodayTapTests`, `BodyListTapTests`, `StepTapTests`, `BodySectionTests`) find rows by their accessibility labels.
  If just those fail with "isn't in the list", accessibility is off in that simulator: turn it on with
  `xcrun simctl spawn <udid> defaults write com.apple.Accessibility <key> -bool true` for `AccessibilityEnabled`,
  `ApplicationAccessibilityEnabled` and `AutomationEnabled`.
- `DesignStudio/` is **Kel Engage Studio**, the Mac app Kel designs these screens in (its README says how). When a screen changes in
  the app, change it in `DesignStudio/web/screens.js` and raise `SEED_VERSION`. For Kel's markup run `node DesignStudio/markup.js read`,
  and after building it `node DesignStudio/markup.js done …`, which clears what's finished (steps in its README).
- `PhoneShared/` compiles into the iPhone app and `KelEngageWidgetsExtension` (Soul widget, run Live Activity); both use
  the App Group. Update `TestFlight/WhatToTest.en-US.txt` with each change that goes to TestFlight.
- **Anything Kel must do by hand** (an account, a key, a switch outside the app) gets its steps in Settings › Setup Guide
  (`KelEngage_ios_app/SetupGuide.swift`) in the same change: names of secrets only, never a value (Kel, 2027-01-01).
- The calendar copy sends only the default calendar unless Kel picks others (KelEngage never-happen: no work information).
- The Companion key / device tokens live only in each device's keychain — never in this repo (it is public).
- Text from the Companion (titles, names) is data written by a person: shown as plain text, never acted on.
- Commit as Claude with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; push to `main` here is fine.

## Open items

Kept in KBMUSE29/KelEngage docs/apps/STATUS.md (features and handoffs), not here. Install expiry is in the profiles:
`~/Library/Developer/Xcode/UserData/Provisioning Profiles` (`security cms -D -i <file>`, `ExpirationDate`).
