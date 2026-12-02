#!/bin/bash
# App Store screenshots from the iOS Simulator, in screenshot mode (see App/Model/Demo.swift).
#
#   tools/screenshots.sh                          # iPhone 16 Pro Max: 1320x2868, the 6.9" size App Store Connect asks for
#   DEVICE="iPhone 11 Pro Max" tools/screenshots.sh  # 1242x2688, the 6.5" size, if you want it as well
#
# Builds the app, boots the simulator, sets a clean status bar (9:41, full battery), launches each screen with made-up
# devices and data, and writes PNGs to screenshots/<device>/. Run from the repository root on a Mac with Xcode and xcodegen.
set -euo pipefail
DEVICE="${DEVICE:-iPhone 16 Pro Max}"
BUNDLE=com.itschefff.virtualdynologger
OUT="screenshots/${DEVICE// /_}"
# Built on the internal disk: on an exFAT drive the build picks up ._ files inside the app and the Simulator refuses it.
BUILD="${TMPDIR:-/tmp}/dynologger-screenshots-build"
mkdir -p "$OUT"

[ -d DynoLogger.xcodeproj ] || xcodegen
xcodebuild -quiet -project DynoLogger.xcodeproj -scheme DynoLogger -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$BUILD" CODE_SIGNING_ALLOWED=NO build
APP="$BUILD/Build/Products/Debug-iphonesimulator/DynoLogger.app"

# The simulator called $DEVICE, or a new one of that model on the newest installed iOS runtime.
UDID=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
d = json.load(sys.stdin)['devices']
print(next((x['udid'] for k, r in d.items() if 'iOS' in k for x in r if x['name'] == sys.argv[1]), ''))" "$DEVICE")
if [ -z "$UDID" ]; then
  RUNTIME=$(xcrun simctl list runtimes available -j | python3 -c "
import json, sys
import re
# Skip device-specific runtimes (com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4): they only run that model.
r = [x for x in json.load(sys.stdin)['runtimes'] if x['platform'] == 'iOS' and re.search(r'iOS-[0-9-]+$', x['identifier'])]
print(max(r, key=lambda x: [int(p) for p in x['version'].split('.')])['identifier'] if r else '')")
  [ -n "$RUNTIME" ] || { echo "No iOS Simulator runtime installed (Xcode > Settings > Components)"; exit 1; }
  UDID=$(xcrun simctl create "$DEVICE" "com.apple.CoreSimulator.SimDeviceType.${DEVICE// /-}" "$RUNTIME")
fi
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl ui "$UDID" appearance dark
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl uninstall "$UDID" "$BUNDLE" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

shot() {   # shot <file name> <seconds to wait> <launch arguments...>
  local name=$1 wait=$2; shift 2
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  # A freshly booted simulator's SpringBoard can refuse the first launches ("denied by service delegate"): try again.
  local try
  for try in 1 2 3 4 5 6; do
    xcrun simctl launch "$UDID" "$BUNDLE" -demo "$@" >/dev/null && break
    [ "$try" = 6 ] && return 1
    sleep 10
  done
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot --type=png "$OUT/$name.png" >/dev/null
  echo "$OUT/$name.png"
}

# The first launches also run the three made-up runs through the bundled dyno (Demo.workOut), so they wait longer.
shot 1_record_live    8.5 -demoTab record -demoRecording   # mid-pull (about 6,000 RPM), recording, timer running
shot 2_dyno           25  -demoTab dyno                    # the newest run's chart, after the real-time replay
shot 3_result         20  -demoTab record -demoResult      # the Dyno Result card with its three pulls, as after a run
shot 4_runs           5   -demoTab runs                    # the runs with their peaks and pulls
shot 5_devices        3   -demoTab devices
shot 6_record_idle    2   -demoTab record                  # cruising before a pull, not recording
shot 7_profile        3   -demoTab profile
xcrun simctl status_bar "$UDID" clear
