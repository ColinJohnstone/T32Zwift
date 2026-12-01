# T3 Garmin Bridge — macOS companion

Swift package containing the platform-independent core (`T3Core`) and the
macOS SwiftUI application (`T3GarminBridge`).

| Target | Folders | Builds on |
|---|---|---|
| `T3Core` | `Models/ FTMS/ Protocols/ Services/ Diagnostics/` | Linux + macOS |
| `T3BluetoothMac` | `Bluetooth/` | macOS only (CoreBluetooth) |
| `T3GarminBridge` (app) | `App/ Views/` | macOS only (SwiftUI) |
| `T3CoreTests` | `Tests/T3CoreTests/` | Linux + macOS |

```bash
swift test                      # core tests (works in the Linux cloud container too)
./Scripts/build-app.sh          # macOS: builds build/T3 Garmin Bridge.app
open "build/T3 Garmin Bridge.app"
```

See `../../Documentation/LOCAL_TESTING.md` for the full hardware test procedure.
