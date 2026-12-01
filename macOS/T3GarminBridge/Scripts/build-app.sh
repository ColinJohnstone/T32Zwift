#!/usr/bin/env bash
# Builds "build/T3 Garmin Bridge.app" from the Swift package (macOS only).
#
# A real .app bundle is required: macOS only grants Bluetooth access to apps
# whose Info.plist contains NSBluetoothAlwaysUsageDescription. Running the bare
# executable with `swift run` may be refused Bluetooth access or crash.
#
# Requirements: macOS 13+, Xcode or the Command Line Tools (Swift 5.9+).
# Usage:  ./Scripts/build-app.sh [debug|release]
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "error: the app bundle can only be built on macOS (CoreBluetooth/SwiftUI)." >&2
  echo "       On Linux run 'swift test' to test the platform-independent core." >&2
  exit 1
fi

swift build -c "$CONFIG" --product T3GarminBridge
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/T3 Garmin Bridge.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/T3GarminBridge" "$APP/Contents/MacOS/T3GarminBridge"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature: enough to run locally and to get a stable Bluetooth permission prompt.
codesign --force --sign - --timestamp=none "$APP"

echo "Built: $(pwd)/$APP"
echo "Run:   open \"$(pwd)/$APP\""
