# T3 Garmin Bridge

Live **Life Fitness T3** treadmill metrics (pace, speed, distance, incline, elapsed
time) on a **Garmin Forerunner 970**, plus a macOS companion app for Bluetooth
discovery, diagnostics and protocol testing.

> **Read-only by design.** Nothing in this project sends speed or incline
> commands to the treadmill. The only Bluetooth writes are the standard
> "enable notifications" descriptor writes. CI enforces this.

## Status

| Part | State | Verified how |
|---|---|---|
| FTMS decoder (Swift `T3Core`) | ✅ implemented | 59 XCTest tests, passing on Linux (cloud) and macOS (CI) |
| Reference decoder + tools (Python) | ✅ implemented | 10 unit tests; cross-checked against the same fixtures |
| Connection state machine (timeouts, backoff, staleness) | ✅ implemented | unit tests, incl. simulated interruptions |
| 30-minute workout simulator / mock treadmill | ✅ implemented | unit tests |
| macOS app (CoreBluetooth + SwiftUI) | ✅ builds in CI (macOS 15, Swift 6.1, no warnings), ⏳ **not yet run with Bluetooth** | download the CI artifact or build on your Mac |
| Garmin Connect IQ app (proof of concept + dashboard) | ✅ written, ⏳ **not yet compiled** | needs Connect IQ SDK on your Mac |
| T3 actually speaks FTMS | ❓ **unknown** | needs a capture from the real treadmill |
| Forerunner 970 can connect to the T3 directly | ❓ **unknown** | needs the watch + treadmill test |

Nothing here has touched real hardware yet. See
[Documentation/LOCAL_TESTING.md](Documentation/LOCAL_TESTING.md) for the next steps.

## Architecture (target)

```
 Life Fitness T3 (Track Connect console)
        │  Bluetooth LE, FTMS 0x1826 / Treadmill Data 0x2ACD (to be confirmed)
        ├──────────────────────────────►  Forerunner 970 Connect IQ app (normal use, Mac off)
        │                                    decode → pace / speed / distance / incline
        └──────────────────────────────►  macOS companion app (diagnostics, captures, simulator)
```

A BLE FTMS treadmill normally accepts **one** connection at a time, so use the
watch **or** the Mac **or** Zwift, not all at once.
Details: [ARCHITECTURE.md](Documentation/ARCHITECTURE.md) ·
[BLUETOOTH_PROTOCOL.md](Documentation/BLUETOOTH_PROTOCOL.md) ·
[GARMIN_COMPATIBILITY.md](Documentation/GARMIN_COMPATIBILITY.md)

## Quick start

**Tests that run anywhere (Linux/macOS):**

```bash
cd macOS/T3GarminBridge && swift test            # Swift core (on Linux: docker run --rm -v "$PWD":/w -w /w swift:6.0-noble swift test)
python3 -m unittest discover -s Tools/tests -v   # Python tools (run from the repo root)
```

**Mac app (macOS 13+, Apple Silicon or Intel):**

```bash
cd macOS/T3GarminBridge
./Scripts/build-app.sh
open "build/T3 Garmin Bridge.app"
```

Or download the `T3GarminBridge-macOS` artifact from the latest GitHub Actions run (see LOCAL_TESTING.md).

**Garmin app:** install the Connect IQ SDK and the VS Code Monkey C extension, open
`Garmin/T3GarminBridge`, then use *Monkey C: Build for Device* → `fr970`. Full steps are in
[INSTALLATION.md](Documentation/INSTALLATION.md).

## Development workflow (cloud ↔ Mac)

1. Code and automated tests are developed in the cloud container (Linux).
2. Push → GitHub Actions builds the macOS app on a real Mac runner.
3. On your Mac: run the app next to the treadmill and **Export JSON** from Diagnostics.
4. Attach the capture to the Claude session, or commit it under `DiagnosticCaptures/` (this repo is public).
5. `python3 Tools/Diagnostics/analyze_export.py <capture>` → decisions → new fixtures → code.

See [CLOUD_DEVELOPMENT.md](Documentation/CLOUD_DEVELOPMENT.md).

## Repository layout

```
macOS/T3GarminBridge/      Swift package: T3Core (portable) + CoreBluetooth layer + SwiftUI app
  FTMS/ Models/ Protocols/ Services/ Diagnostics/   → T3Core (Linux + macOS)
  Bluetooth/                                        → CoreBluetooth (macOS)
  App/ Views/                                       → SwiftUI app (macOS)
  Tests/T3CoreTests/                                → XCTest
Garmin/T3GarminBridge/     Connect IQ watch app (Monkey C) + unit tests
Shared/TestFixtures/       FTMS test vectors shared by Swift, Python and Monkey C
Shared/ProtocolDocumentation/  export format spec
Tools/PacketDecoder/       Python reference decoder, CLI, Monkey C fixture generator
Tools/MockTreadmill/       simulated 30-minute workout / simulated captures
Tools/Diagnostics/         capture analyser
DiagnosticCaptures/        real treadmill captures (public! see README there)
Documentation/             architecture, protocol, Garmin research, testing, troubleshooting
```
