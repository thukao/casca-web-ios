#!/usr/bin/env bash
# Builds Shell.app without an Xcode project:
#
#   ./build.sh device|simulator <output folder> [folder with www/ and shell.json]
#
# Without the third argument the app comes with no page: whoever uses it puts `www/` and
# `shell.json` in the bundle and signs it. Signed ad hoc: that only keeps the place in the
# binary, because tools that sign again on the phone refuse a binary with no signature at all.
#
# SPDX-License-Identifier: MIT
set -euo pipefail

MINIMUM=16.4
ID=io.github.thukao.shell
KIND=${1:?device or simulator}
mkdir -p "${2:?output folder}"
OUT=$(cd "$2" && pwd)
PAGE=${3:-}
case "$KIND" in
  device) SDK=iphoneos; TARGET=arm64-apple-ios$MINIMUM; PLATFORM=IOS; PLIST=iPhoneOS ;;
  simulator) SDK=iphonesimulator; TARGET=$(uname -m)-apple-ios$MINIMUM-simulator; PLATFORM=IOSSIMULATOR; PLIST=iPhoneSimulator ;;
  *) echo "device or simulator, not $KIND" >&2; exit 2 ;;
esac
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SYSROOT=$(xcrun --sdk "$SDK" --show-sdk-path)
SDK_VERSION=$(xcrun --sdk "$SDK" --show-sdk-version)
SDK_BUILD=$(xcrun --sdk "$SDK" --show-sdk-build-version)
XCODE=$(xcodebuild -version | awk 'NR==1 {split($2, v, "."); printf "%02d%d%d", v[1], v[2], v[3]}')
XCODE_BUILD=$(xcodebuild -version | awk 'NR==2 {print $3}')

APP="$OUT/Shell.app"
rm -rf "$APP"
mkdir -p "$APP"

xcrun --sdk "$SDK" swiftc -target "$TARGET" -sdk "$SYSROOT" -O -whole-module-optimization \
  -parse-as-library -swift-version 5 -module-name Shell "$HERE"/Sources/*.swift -o "$APP/Shell"
xcrun strip -x "$APP/Shell"

xcrun --sdk "$SDK" actool "$HERE/Assets.xcassets" --compile "$APP" --platform "$SDK" \
  --minimum-deployment-target "$MINIMUM" --target-device iphone --target-device ipad \
  --output-format human-readable-text
[ -f "$APP/Assets.car" ] || { echo "no Assets.car" >&2; exit 1; }

sed -e "s/@PLATFORM@/$PLIST/" -e "s/@MINIMUM@/$MINIMUM/" "$HERE/Info.plist" > "$APP/Info.plist"
# What Xcode writes about itself.
put() { plutil -insert "$1" -string "$2" "$APP/Info.plist"; }
put DTPlatformName "$SDK"
put DTPlatformVersion "$SDK_VERSION"
put DTPlatformBuild "$SDK_BUILD"
put DTSDKName "$SDK$SDK_VERSION"
put DTSDKBuild "$SDK_BUILD"
put DTXcode "$XCODE"
put DTXcodeBuild "$XCODE_BUILD"
put DTCompiler com.apple.compilers.llvm.clang.1_0
plutil -convert xml1 "$APP/Info.plist"
plutil -lint "$APP/Info.plist"
printf 'APPL????' > "$APP/PkgInfo"
if [ -n "$PAGE" ]; then cp -R "$PAGE/www" "$PAGE/shell.json" "$APP/"; fi

build=$(xcrun vtool -show-build "$APP/Shell")
grep -q "platform $PLATFORM\$" <<< "$build" || { echo "not for $PLATFORM: $build" >&2; exit 1; }
[ "$(awk '$1=="minos" {print $2}' <<< "$build")" = "$MINIMUM" ] || { echo "minimum: $build" >&2; exit 1; }
# Nothing outside the system.
others=$(xcrun otool -L "$APP/Shell" | awk 'NR > 1 {print $1}' | grep -v -e '^/usr/lib/' -e '^/System/Library/' || true)
[ -z "$others" ] || { echo "depends on: $others" >&2; exit 1; }

codesign -f -s - --timestamp=none --identifier "$ID" "$APP"
codesign --verify --strict "$APP"
echo "$APP: $(du -sh "$APP" | cut -f1), SDK $SDK_VERSION, Xcode $XCODE_BUILD"
