#!/bin/sh
# Xcode Cloud runs this after cloning. TestFlight builds come from Kel's Mac (2026-12-23): Xcode Cloud can't make
# KelEngage_ios_app/Store/Rules/ (the rules come from the private KelEngage repo), and a build without them would ship
# Snapshot and To-dos that can't work. So stop here, with the reason in the build log.
echo "error: TestFlight builds come from the Mac (scripts/rules-bundle.sh, then archive). See README › Xcode Cloud." >&2
exit 1
