# Installation

## macOS companion app

Requirements: macOS 13 Ventura or newer and Bluetooth LE (every Apple Silicon Mac).

### Option 1: download the CI build (no developer tools needed)

1. GitHub → **Actions** → latest successful **CI** run → artifact **T3GarminBridge-macOS**.
2. Unzip it, then double-click `T3GarminBridge-macOS.tar.gz` to extract **T3 Garmin Bridge.app**.
3. The app is ad-hoc signed, not notarized, so macOS will block the first launch. Clear the quarantine flag once:

   ```bash
   xattr -dr com.apple.quarantine ~/Downloads/"T3 Garmin Bridge.app"
   ```

   Or right-click the app → **Open** → **Open**.
4. Allow Bluetooth when prompted.

### Option 2: build from source

```bash
xcode-select --install          # Command Line Tools, if you don't have Xcode
git clone https://github.com/ColinJohnstone/T32Zwift.git
cd T32Zwift/macOS/T3GarminBridge
swift test                      # optional: run the test suite
./Scripts/build-app.sh
open "build/T3 Garmin Bridge.app"
```

Use the `.app` bundle rather than `swift run`: macOS grants Bluetooth only to apps
whose Info.plist declares `NSBluetoothAlwaysUsageDescription`.

## Garmin Connect IQ app

1. Install **Visual Studio Code** and the **Monkey C** extension (by Garmin).
2. Install the **Connect IQ SDK Manager** from developer.garmin.com/connect-iq/sdk/, sign in, then download the latest SDK and the **Forerunner 970** device.
3. VS Code → Command Palette → **Monkey C: Generate a Developer Key**, and keep it outside the repo. `.gitignore` already blocks `developer_key*`.
4. Open the folder `Garmin/T3GarminBridge`.
5. **Monkey C: Build for Device** → `fr970` produces `T3GarminBridge.prg`.
6. Copy it to the watch:
   - Connect the FR970 by USB. On macOS, Garmin watches use MTP, so use **OpenMTP** (free) or Android File Transfer.
   - Copy the `.prg` into `GARMIN/APPS/` on the watch, then disconnect.
7. On the watch: **Activities & Apps** (or the apps list) → **T3 Bridge**.

Command-line alternative:

```bash
monkeyc -d fr970 -f Garmin/T3GarminBridge/monkey.jungle -o T3GarminBridge.prg -y /path/to/developer_key.der
```
