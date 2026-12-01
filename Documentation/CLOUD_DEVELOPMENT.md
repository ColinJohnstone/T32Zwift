# Cloud development

## Environment inspection (2026-12-01)

| Item | Result |
|---|---|
| OS | Ubuntu 24.04.5 LTS, x86_64, 4 vCPU, 15 GB RAM |
| Swift | **not installed natively**; available through Docker image `swift:6.0-noble` (Swift 6.0.3) |
| Xcode / macOS SDK / CoreBluetooth / SwiftUI | **unavailable** (Linux) |
| Connect IQ SDK / `monkeyc` / simulator | **unavailable**: `developer.garmin.com` is blocked by the network policy, and device files need a Garmin account login |
| Python | 3.13 (stdlib only for the tools; Pillow used once to draw the launcher icon) |
| Node | 22 (unused) |
| Docker | available |
| Bluetooth, treadmill, watch | **no access** (by design) |

## What runs where

| Task | Cloud (Linux) | GitHub Actions | Your Mac |
|---|---|---|---|
| FTMS decoder, metrics engine, state machine, simulator tests (`swift test`) | ✅ | ✅ Linux + macOS | ✅ |
| Python tools + tests | ✅ | ✅ | ✅ |
| Swift export → Python analyser interop | ✅ | ✅ | ✅ |
| Monkey C fixture generation / staleness check | ✅ | ✅ | ✅ |
| Compile CoreBluetooth layer + SwiftUI app | ❌ | ✅ `macos-app` job | ✅ |
| Run the Mac app with Bluetooth | ❌ | ❌ | ✅ |
| Compile / test the Garmin app | ❌ | ❌ (needs SDK login) | ✅ |
| Run on the Forerunner 970 | ❌ | ❌ | ✅ |

## Running the tests in the cloud container

```bash
cd /home/user/t32zwift
docker run --rm -v "$PWD":/repo -w /repo/macOS/T3GarminBridge swift:6.0-noble swift test
python3 -m unittest discover -s Tools/tests -v
python3 Tools/PacketDecoder/generate_monkeyc_fixtures.py --check
```

## Hardware feedback loop

1. Push. GitHub Actions builds the Mac app and publishes it as an artifact.
2. On the Mac: capture following [LOCAL_TESTING.md](LOCAL_TESTING.md).
3. Upload by attaching the `.json` to the Claude session, or commit it to `DiagnosticCaptures/` (public repo, see its README).
4. In the cloud: `python3 Tools/Diagnostics/analyze_export.py <file>`, then update BLUETOOTH_PROTOCOL.md, add packets from the capture to `Shared/TestFixtures/`, and adjust code.
5. Repeat.

## Simulated data

- `WorkoutSimulator` (Swift) and `mock_treadmill.py` (Python) produce the same 30-minute interval workout: 8 → 11.5/12/12.5 km/h intervals, a 4 % hill, a 7 km/h cool-down, ≈ 4.98 km.
- Simulated output is labelled everywhere: `isSimulated: true` in exports, a SIMULATED banner on the Mac, DEMO DATA on the watch, and the name "T3 SIM" for the Mac's BLE peripheral.
- Simulated data is never committed as if it were a capture.

## Known build limitations

- The macOS app cannot be compiled in this Linux container. The `macos-app` CI job compiles it on every push (first build needed one fix: a missing public initializer). It has not yet been run against real Bluetooth hardware.
- The Garmin code has never been compiled. The first local `monkeyc` run will surface any API signature mismatches; send the compiler output back.
