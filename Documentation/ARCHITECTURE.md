# Architecture

## Goals and constraints

- The watch shows live treadmill pace, speed, distance, incline and elapsed time, with no Mac needed during a run.
- The Mac companion handles discovery, diagnostics, captures, protocol testing and simulation.
- Read-only: the software never controls the treadmill.
- Stale or missing data is never shown as if it were current.
- Development happens in a Linux cloud container that has no access to Bluetooth, the treadmill or the watch.

## Components

```
┌──────────────────────────── macOS/T3GarminBridge (Swift package) ─────────────────────────────┐
│                                                                                                │
│  T3Core  (pure Swift + Foundation — builds and tests on Linux)                                 │
│  ├─ FTMS/         ByteReader, TreadmillDataParser (+ encoder for simulation),                  │
│  │                Feature / Range / Status / Training Status / advertisement parsers           │
│  ├─ Models/       TreadmillMetrics, Metric<T> (measured|calculated), ConnectionState, units    │
│  ├─ Protocols/    GATT snapshot types, ProtocolIdentifier, ReadOnlyPolicy                      │
│  ├─ Services/     MetricsEngine, ConnectionStateMachine, WorkoutSimulator                      │
│  └─ Diagnostics/  DiagnosticRecorder, DiagnosticExport (JSON), CSV exporter                    │
│                                                                                                │
│  T3BluetoothMac  (CoreBluetooth — macOS only)                                                  │
│  ├─ BluetoothManager            central: scan, connect, GATT discovery, reads, subscriptions   │
│  └─ SimulatedTreadmillPeripheral  the Mac advertises as FTMS treadmill "T3 SIM" (watch tests) │
│                                                                                                │
│  T3GarminBridge app  (SwiftUI — macOS only)                                                    │
│  ├─ AppModel      wires Bluetooth/simulator → MetricsEngine → views; exports                   │
│  └─ Views/        Dashboard, Discovery (+GATT tree), Diagnostics, Settings                      │
└────────────────────────────────────────────────────────────────────────────────────────────────┘

┌──────────── Garmin/T3GarminBridge (Monkey C, Connect IQ watch app, fr970) ────────────┐
│  FtmsDecoder        same decoding rules and test vectors as the Swift/Python decoders   │
│  TreadmillMetrics   same display rules as MetricsEngine                                │
│  ConnectionManager  same lifecycle as ConnectionStateMachine (Monkey C port)           │
│  FtmsBleDelegate    Toybox.BluetoothLowEnergy callbacks → ConnectionManager            │
│  DemoSource         simulated workout producing real FTMS packets                       │
│  MainView / DiagnosticsView / MainDelegate (menu: units, diagnostics, reconnect, demo) │
└─────────────────────────────────────────────────────────────────────────────────────────┘

Tools/ (Python, stdlib only): reference decoder, mock treadmill, capture analyser, fixture generator
Shared/TestFixtures/ftms_fixtures.json: single source of truth for decoder tests in all three languages
```

## Separation of concerns

| Concern | Where | Depends on Bluetooth? |
|---|---|---|
| Byte parsing | `FTMS/` | no |
| Turning packets into display values | `MetricsEngine` | no |
| Connection decisions (timeouts, backoff, staleness) | `ConnectionStateMachine` | no; emits commands |
| Bluetooth I/O | `BluetoothManager` | yes; executes commands, feeds events |
| UI | `Views/` | no; observes `AppModel` / `BluetoothManager` |

The state machine is a pure value type: `handle(event) -> [Command]`. Timers
are commands too (`setTimer(kind, seconds)`), so every reconnect and timeout
path is unit tested without hardware or a real clock. The Bluetooth layer
only executes commands and turns CoreBluetooth callbacks into events.

## Data flow (live)

```
CoreBluetooth notify(0x2ACD) ──bytes──► AppModel.ingest ──► MetricsEngine.ingest(raw:at:)
          │                                   │                    │ TreadmillDataParser.parse
          │                                   │                    ▼
          │                                   │            latest-value-wins merge,
          │                                   │            pace calc, distance rules
          │                                   ▼
          └─► ConnectionStateMachine(.dataReceived) ──► setTimer(.stale, 3 s)

UI tick (2 Hz) ──► MetricsEngine.snapshot(at: now, connectionState:) ──► isStale? ──► views
```

## Shared data model

`TreadmillMetrics` (Swift) / `TreadmillMetrics` (Monkey C):

| Field | Type | Source rule |
|---|---|---|
| `instantaneousSpeedKmh` | `Metric<Double>?` | measured (0x2ACD) |
| `averageSpeedKmh` | `Metric<Double>?` | measured if reported, else calculated = distance / elapsed |
| `paceSecondsPerKm` | `Metric<Double>?` | always calculated = 3600 / speed; nil below 1 km/h |
| `totalDistanceMeters` | `Metric<Double>?` | measured if the treadmill ever reports it; otherwise integrated from speed (calculated) |
| `inclinePercent` | `Metric<Double>?` | measured only, never invented |
| `elevationGainMeters` | `Metric<Double>?` | measured only |
| `elapsedTimeSeconds` | `Metric<Int>?` | measured if reported, else calculated from first belt movement |
| `remainingTimeSeconds`, `heartRateBpm` | `Metric<Int>?` | measured only |
| `connectionState` | `ConnectionState` | from the state machine |
| `lastUpdatedTimestamp` | `Date?` | time of last valid packet |
| `isStale` | `Bool` | no packet for > 3 s, or state is not `.streaming` |

`nil` always means *not available*; views show `--`, never `0`. Calculated
values carry a **CALC** badge on the Mac and a `(calc)` label on the watch.

## Connection lifecycle

```
idle ─start─► scanning ─discovered(FTMS treadmill / remembered id)─► connecting ─connected─► discoveringServices
  ▲               │ scan timeout                         │ timeout/fail                       │ 0x2ACD found        │ not found
  │               ▼                                      ▼                                    ▼                    ▼
  │         reconnecting(n, backoff 1,2,4,8,16,30 s) ◄───┴──────────────  subscribing ─subscribed─► waitingForData   failed
  │               ▲   ▲                                                       │ timeout             │ data
  │               │   └──────────── dataLost (15 s) ◄── stale (3 s) ◄── streaming ◄─────────────────┘
  └──── stop ─────┘                                   data ─────────────────►┘
```

An optional retry limit ends in `failed`. Bluetooth power/permission loss goes
to `bluetoothUnavailable`; acquisition resumes when Bluetooth returns.

## Cross-language consistency

The same behaviour exists in Swift, Python and Monkey C, so drift is the main
risk. Mitigations:

- `Shared/TestFixtures/ftms_fixtures.json` is the single source of decoder test vectors.
- Swift and Python tests read it directly. Monkey C tests use `tests/FixtureVectors.mc`, which is generated from it; CI fails if that file is stale.
- CI writes an export with the Swift exporter and analyses it with the Python analyser.

## Safety design

- There is no code path that writes characteristic values. CI greps for `.writeValue(` in `macOS/` and for any watch-side `requestWrite` other than the CCCD enable value.
- `ReadOnlyPolicy.maySubscribe` refuses the Fitness Machine Control Point (0x2AD9).
- The Mac's simulated treadmill exposes no control point at all.

## Future: native Garmin activity recording

Out of scope for v1. The options are evaluated in
[GARMIN_COMPATIBILITY.md](GARMIN_COMPATIBILITY.md#future-recording-into-the-native-indoor-run).
