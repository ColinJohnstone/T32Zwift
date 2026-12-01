# Garmin compatibility (Forerunner 970)

Status: **T3 confirmed as FTMS (gate 1 passed); watch-to-treadmill test pending.**
Do not treat direct connection as working until the watch test in
[LOCAL_TESTING.md](LOCAL_TESTING.md) Part 6C passes.

## Hardware results so far

| Date | Test | Result |
|---|---|---|
| 2026-11-30 | Mac capture of the T3 | Standard FTMS confirmed; details in [BLUETOOTH_PROTOCOL.md](BLUETOOTH_PROTOCOL.md#discovered-services-on-the-real-t3-capture-2026-11-30) |
| 2026-11-30 | FR970 native sensor search (Sensors & Accessories → Add New) | **T3 not listed.** The FR970 does not pair FTMS treadmills natively, so the Connect IQ app remains the path. |

What the capture means for the watch app (all handled in v0.2.0):

1. **Discovery:** the T3 does not advertise the FTMS UUID in a service list. It sends FTMS *service data* (`01 01 00`) in a separate advertising packet, plus the name "Treadmill" and company ID 0x0330. The watch matches any of these (`AdvertParser` + `candidateReason`), verifies FTMS after connecting, and skips non-FTMS devices instead of failing.
2. **Packet size:** the T3 sends 31-byte records in one notification. If Connect IQ keeps the default 20-byte notification size, the record is either fragmented (merged by the app) or truncated (decoded up to the first incomplete group; speed, distance and incline survive). Diagnostics shows `Len`, `Pkts ok/bad/cut` and `Cut at` so the first watch test shows which case applies.
3. **Distance:** if the T3's distance never moves while speed integrates past 250 m, the watch switches to calculated distance (`Dist: calc (T3 stuck)`). Coarse 0.01-mile steps are still trusted.

## Research method and limits

`developer.garmin.com` (API reference and SDK downloads) is **blocked by the cloud
environment's network policy**, so the official API pages could not be read
directly. Findings come from web search results that quote Garmin's API
reference and from the Connect IQ developer forums. Each finding has a
confidence level. The Monkey C code follows the API as documented in those
sources and in the SDK's BLE samples; the first local compile will confirm the
exact signatures.

## Answers to the compatibility questions

| # | Question | Finding | Confidence |
|---|---|---|---|
| 1 | Does the FR970 support BLE central in Connect IQ? | `Toybox.BluetoothLowEnergy` provides "generic BLE communication functionality in the **central** role: scan for peripherals, pair with sensors, GATT operations". FR970 is in the Connect IQ device reference (`fr970`). API level 3.1+ required. | High for the API; FR970 support **assumed** (current flagship, same generation as FR965) |
| 2 | Can apps scan for BLE peripherals? | Yes: `setScanState(SCAN_STATE_SCANNING)` → `BleDelegate.onScanResults`. | High |
| 3 | Can it connect to a standard FTMS peripheral? | Yes in principle: `pairDevice(scanResult)`. Developers report building FTMS treadmill clients (forum thread "Developing a CIQ BLE Client for Treadmill and Fitness Equipment"). | Medium-high |
| 4 | Can it subscribe to FTMS notifications? | Yes: write `01 00` to the CCCD of 0x2ACD; data arrives in `onCharacteristicChanged`. A forum report confirms that Treadmill Data needs its notify descriptor enabled to get more than one data point. | Medium-high |
| 5 | Are the GATT characteristics accessible? | Only those declared in a **registered profile** (`registerProfile`). Forum reports put the limit at **3 registered profiles/services**; registration lasts until the app exits. We register one service (0x1826) with one characteristic (0x2ACD + CCCD). | Medium |
| 6 | Connection restrictions? | Pairing **does not persist** across app launches (re-pair each start; the app handles this). Writes are limited to **20 bytes** (irrelevant here: we write 2). The CIQ BLE stack is described as "very basic", with one request in flight at a time. The **treadmill** probably allows only one central, so Zwift and the Mac app must be disconnected. | Medium |
| 7 | Background communication? | `BluetoothLowEnergy` lists **Background** among its app types, but background processes run briefly and periodically. They cannot keep a live 1 Hz stream. Not useful for a live display. | Medium |
| 8 | Does it coexist with normal watch functions? | A watch app runs in the foreground; the watch's own sensors (HR, footpod, Garmin's own BLE/ANT+) keep working. The watch app is **not** a native activity: it does not record a FIT file unless extended with `ActivityRecording`. | Medium |

**Do not confuse directions:** Garmin *broadcasting* heart rate to Zwift
(watch = peripheral) is unrelated to the watch *receiving* treadmill data
(watch = central). Only the latter matters here.

Also worth checking on the watch itself (30 seconds): some recent Garmin models
can pair FTMS equipment natively. Go to **Settings → Sensors & Accessories →
Add New** with the treadmill awake and Zwift closed, and see whether it offers
the T3. If it does, that is a native alternative for recording (see below). I
could not confirm FR970 native FTMS-treadmill support from any official source.

## API surface used by the watch app

```
BluetoothLowEnergy.setDelegate(delegate)
BluetoothLowEnergy.registerProfile({:uuid => 0x1826, :characteristics => [{:uuid => 0x2ACD, :descriptors => [cccdUuid()]}]})
BluetoothLowEnergy.setScanState(SCAN_STATE_SCANNING | SCAN_STATE_OFF)
BluetoothLowEnergy.pairDevice(scanResult) -> Device or null
BluetoothLowEnergy.unpairDevice(device)
ScanResult.getServiceUuids() / getDeviceName() / getRssi() / isSameDevice()
Device.getService(uuid) / isConnected() / getName()
Service.getCharacteristic(uuid);  Characteristic.getDescriptor(cccdUuid())
Descriptor.requestWrite([0x01, 0x00]b)           // the ONLY write
BleDelegate.onProfileRegister / onScanResults / onConnectedStateChanged /
            onDescriptorWrite / onCharacteristicChanged
```

Known simulator caveat (forum): `onProfileRegister` may not fire in the
simulator. The app falls back after 5 s. The simulator has no BLE without extra
hardware, so the app has a **Demo data** mode.

## Decision gates

1. ✅ **Mac capture shows FTMS 0x2ACD on the T3** (2026-11-30) → proceed with direct watch connection (Phase 5 test).
2. **The watch PoC connects and receives data** → finish the dashboard (Phase 6). The UI is already built.
3. If gate 1 fails (proprietary protocol): write an adapter from captures. The watch app can register vendor UUIDs instead.
4. If gate 2 fails (watch cannot connect, drops, or refuses pairing): choose an alternative below. Nothing will be switched silently; the choice is yours.

## Alternative architectures

| | A. Mac → ANT+ foot pod | B. Mac → BLE foot pod (RSC) | C. Dedicated bridge hardware | D. Connect IQ **data field** (direct) |
|---|---|---|---|---|
| How | Mac reads FTMS and transmits ANT+ Stride-based Speed & Distance (SDM) via a USB ANT+ stick | Mac reads FTMS and advertises Running Speed & Cadence 0x1814 via `CBPeripheralManager` | ESP32 or nRF52 board: BLE central to the T3, BLE RSC and/or ANT+ SDM out | The same BLE code as the watch app, running as a data field inside Garmin's Indoor Run |
| Watch sees | native foot pod | native foot pod (**if** FR970 accepts BLE foot pods) | native foot pod | treadmill fields on a data screen |
| **Recorded in native activity** | **yes** (speed/distance/pace) | **yes** (if accepted) | **yes** | display only (plus optional custom FIT fields) |
| Mac needed during runs | yes | yes | **no** | **no** |
| Extra hardware | ANT+ USB stick (~US$25–50) | none | ~US$10–30 board, or commercial "RunBridge" (vendor claims FTMS → footpod; price not checked) | none |
| Risks | macOS has no official ANT+ USB drivers; needs a libusb-based implementation | Garmin BLE foot-pod support on FR970 unverified; foot-pod incline is not part of RSC | firmware to write and maintain; ANT+ needs licensing for distribution | same BLE limits as the watch app; data field memory limits |
| Incline | not carried | not carried (RSC has no incline) | not via foot pod; possible via a CIQ field | **yes** |
| Validation needed | FR970 pairs ANT+ SDM (very likely; standard Garmin feature) | FR970 pairs a BLE RSC sensor | same as A/B | same as the watch app PoC |

Notes:
- **B is implemented (Mac app v0.3.0, `FootPodBridge`)**: RSC service 0x1814 named "T3 Footpod", sending speed (1/256 m/s) and total distance (0.1 m) on each real treadmill update, with cadence 0. Incline could be added later through a Connect IQ data field.
- A, B and C make the **native Indoor Run** record correct speed and distance, which v1 deliberately leaves out of scope. B costs nothing to try once the Mac app has an RSC emulator. That is a small addition: the Mac app already runs as a BLE peripheral for "T3 SIM".
- D is the most attractive follow-up to the watch app: one codebase, data on screen during a normal Indoor Run, no extra hardware.
- Foot-pod emulation reports speed and distance only; incline is lost in A, B and C.

## Future: recording into the native Indoor Run

A Connect IQ app **cannot inject** speed or distance into Garmin's native activity
metrics. Options, in order of preference:

1. **Foot-pod emulation** (A/B/C above): the native activity records them.
2. **Connect IQ data field** with `FitContributor`: adds *custom* developer fields (e.g. treadmill speed, incline) to the native FIT file. Native pace and distance still come from the watch's accelerometer.
3. **Watch app with `ActivityRecording`**: records its own FIT session. Garmin will not use the treadmill values as native speed/distance unless written as developer fields.

## Sources

- Garmin Connect IQ API reference, module `Toybox.BluetoothLowEnergy` (quoted via search results; direct access blocked here)
- Garmin forums: "Developing a CIQ BLE Client for Treadmill and Fitness Equipment"; "BLE notification not appearing for FTMS BLE"; "ble registerprofile … remove registered profiles"; "Profile Registration Unhandled Error"; "multiple data fields from single ble connection"; BLE writes > 20 bytes bug report (FR965)
- Garmin device reference listing `fr970`
- Garmin FR970 manual, Indoor Activities and Wireless Sensors pages
- the5krunner, "RunBridge: Fix Indoor Treadmill Pace on Your Garmin Watch" (vendor claims, not verified)
