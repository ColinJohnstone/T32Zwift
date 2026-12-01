# Installation

The full walkthrough, including what to do at the treadmill and with the watch,
is in [LOCAL_TESTING.md](LOCAL_TESTING.md). This page is the short reference.

## macOS companion app

Requirements: macOS 13 Ventura or newer on an Apple Silicon Mac. The CI build
is arm64; build from source on an Intel Mac.

### Option 1: CI build (no developer tools)

1. GitHub → **Actions** → newest green **CI** run → **Artifacts → T3GarminBridge-macOS** (sign-in required).
2. Unzip, then double-click `T3GarminBridge-macOS.tar.gz` to get **T3 Garmin Bridge.app**.
3. The app is ad-hoc signed and not notarized, so clear the download quarantine once:

   ```bash
   xattr -dr com.apple.quarantine "/path/to/T3 Garmin Bridge.app"
   ```

   (Tip: type the command, then drag the app onto the Terminal window to fill in its path.)
   Without Terminal on **macOS 15**: open the app, click **Done**, then **System Settings → Privacy & Security → Open Anyway**.
   On **macOS 13/14**: right-click → **Open** → **Open**. (macOS 15 removed this shortcut.)
4. Open the app and click **Allow** for Bluetooth.

### Option 2: build from source

```bash
xcode-select --install                # Command Line Tools (includes git and Swift)
git clone https://github.com/ColinJohnstone/T32Zwift.git
cd T32Zwift/macOS/T3GarminBridge
./Scripts/build-app.sh
open "build/T3 Garmin Bridge.app"
swift test                            # optional; needs the full Xcode app (XCTest)
```

Use the `.app` bundle, not `swift run`: macOS grants Bluetooth only to apps
whose Info.plist declares `NSBluetoothAlwaysUsageDescription`.

## Garmin Connect IQ app

1. Install **VS Code** and the **Monkey C** extension (publisher: Garmin).
2. Install the **Connect IQ SDK Manager** (developer.garmin.com/connect-iq/sdk/), sign in, download the latest SDK (**Use as Current SDK**) and the **Forerunner 970** device.
3. ⌘⇧P → **Monkey C: Verify Installation**, then **Monkey C: Generate a Developer Key**. Store the key outside the repo; `.gitignore` blocks `developer_key*` anyway.
4. Open the folder `Garmin/T3GarminBridge` (from `git clone` or GitHub **Code → Download ZIP**).
5. ⌘⇧P → **Monkey C: Run Tests** (simulator) and **Monkey C: Build for Device** → `fr970` → `T3GarminBridge.prg`.
6. Copy the `.prg` to the watch's **GARMIN/APPS** folder. Macs see newer Garmin watches over MTP, so use **OpenMTP** and quit Garmin Express first.
7. On the watch: START → Activities & Apps → **T3 Bridge** (add it to the list if it isn't shown).

Command line:

```bash
monkeyc -d fr970 -f Garmin/T3GarminBridge/monkey.jungle -o T3GarminBridge.prg -y /path/to/developer_key
```
