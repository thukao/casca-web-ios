#!/usr/bin/env bash
# Runs a UI test that comes with the app (`Hands.swift` in the draft's zip) against it: real taps,
# the keyboard, the system's own sheets. hands.sh <folder> <phone model>; the pictures go to out/.
#
# SPDX-License-Identifier: MIT
set -euo pipefail
IN=$1
MODEL=$2
mkdir -p out
exec > out/hands.log 2>&1 # The log of a public repository is public.
APP=$(echo "$IN"/Payload/*.app)
ID=$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")
codesign -f -s - --timestamp=none "$APP"
RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"]
print(max(rs, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])')
UDID=$(xcrun simctl create hands "$MODEL" "$RUNTIME")

command -v xcodegen || brew install --quiet xcodegen
mkdir -p ui/Host ui/Hands
cp "$IN/Hands.swift" ui/Hands/
cat > ui/Host/Host.swift <<'SWIFT'
import SwiftUI
@main struct Host: App { var body: some Scene { WindowGroup { Text("host") } } }
SWIFT
cat > ui/project.yml <<YML
name: UI
options: { bundleIdPrefix: io.github.thukao }
settings: { SWIFT_VERSION: 5.0, IPHONEOS_DEPLOYMENT_TARGET: 17.0, CODE_SIGN_IDENTITY: "-", GENERATE_INFOPLIST_FILE: YES }
targets:
  Host: { type: application, platform: iOS, sources: [Host] }
  Hands:
    type: bundle.ui-testing
    platform: iOS
    sources: [Hands]
    dependencies: [{ target: Host }]
schemes:
  Hands:
    build: { targets: { Host: all, Hands: all } }
    test: { targets: [Hands], environmentVariables: { APP_ID: "$ID" } }
YML
(cd ui && xcodegen generate)
xcrun simctl boot "$UDID"
xcodebuild build-for-testing -project ui/UI.xcodeproj -scheme Hands -destination "id=$UDID" -derivedDataPath ui/build -quiet &
BUILD=$!
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
for s in photos-add microphone camera; do xcrun simctl privacy "$UDID" grant $s "$ID" || true; done
for f in "$IN"/media/*; do xcrun simctl addmedia "$UDID" "$f"; done
wait $BUILD
status=0
xcodebuild test-without-building -project ui/UI.xcodeproj -scheme Hands -destination "id=$UDID" \
  -derivedDataPath ui/build -resultBundlePath out/hands.xcresult || status=$?
xcrun xcresulttool export attachments --path out/hands.xcresult --output-path out/pictures || true
rm -rf out/hands.xcresult
cp "$(xcrun simctl get_app_container "$UDID" "$ID" data)/Documents/report.json" out/ || true
exit $status
