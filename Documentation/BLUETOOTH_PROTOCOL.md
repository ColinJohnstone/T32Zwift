# Bluetooth protocol

## What is known about the Life Fitness T3 (updated 2026-12-01)

| Claim | Evidence | Status |
|---|---|---|
| The T3 exposes **standard FTMS** (0x1826) with Treadmill Data (0x2ACD) | First capture, 2026-11-30: full GATT table; 270 notifications decoded with 0 errors | ✅ **Confirmed** |
| Speed decodes correctly | Mac dashboard matched the console (user check, 2026-11-30) | ✅ Confirmed (low speeds only so far) |
| Distance updates correctly | Stayed 0 m over a 36 s / 15.8 m test (just under 0.01 mi) | ❓ Needs a longer run |
| Incline decodes correctly | Field present; incline was not changed during the test | ❓ Needs an incline test |
| Garmin FR970 pairs it natively | FR970 sensor search did not list the T3 | ❌ Not natively (see GARMIN_COMPATIBILITY.md) |
| Only one central at a time | Not tested | Likely |

### Discovered services on the real T3 (capture 2026-11-30)

**Console:** Device Information: manufacturer "Life Fitness", firmware **9.18**, software **2.1.6**
(model and hardware strings are "0"). The radio is a Nordic nRF-based module: the
Nordic Secure DFU service is present.

**Advertising:**
- Local name **"Treadmill"**, connectable; manufacturer data with company ID **0x0330**, payload `83 02`.
- FTMS Service Data **`01 01 00`** (fitness machine available, type = treadmill) arrives in a **separate advertising packet**. macOS delivered it 6 ms after the name.
- **No 16-bit service UUID list was seen.** Scanners that filter on the 0x1826 UUID may never see the T3. The watch app therefore matches on FTMS service data, the name, or the company ID, and confirms FTMS after connecting.

**GATT table:**

| Service | Characteristics |
|---|---|
| 0x180A Device Information | 2A29 manufacturer, 2A24 model, 2A25 serial (never read by this project), 2A27 hardware, 2A26 firmware, 2A28 software, 2A50 PnP ID |
| **0x1826 Fitness Machine** | **2ACC** Feature (read), **2AD3** Training Status (read, notify), **2ADA** Status (notify), **2ACD Treadmill Data (notify)**, 2AD9 Control Point (write w/o response, indicate; never used), **2AD5** Inclination Range (read). There is **no** 2AD4 Supported Speed Range. |
| 0xFE59 Nordic Secure DFU | 8EC90003-… buttonless DFU (write, indicate): firmware update, never touched |
| 0xFE13 | 2ADB (write w/o response), 2ADD (read, notify): purpose unknown |
| 0000FD00-EBAE-4526-9511-8357C35D7BE2 | FD01 (write w/o response), FD02 (read): purpose unknown |
| A026EE07-0A7D-4AB3-97FA-F1500F9FEB8B | Life Fitness proprietary, 9 characteristics; A026E01D notifies 26 bytes at 1 Hz (see below) |
| 4B480001-6E6F-7274-6870-6F6C65656E67 | UUID spells "northpoleeng" (North Pole Engineering); 4B480002 notify, 4B480003 write w/o response |

**Fitness Machine Feature** `3D9E0000 02000000`: average speed, total distance,
inclination, elevation gain, pace, expended energy, heart rate, MET, elapsed time,
force on belt & power output. Target settings: **inclination target only**. The T3
does not accept speed targets, which matches Zwift not controlling the belt speed.

**Supported Inclination Range** `0000 9600 0500`: 0–15 % in 0.5 % steps.

**Treadmill Data** (0x2ACD):
- Flags **0x17BE** in every packet: speed, average speed, total distance, inclination + ramp, elevation gain, instantaneous pace, expended energy, heart rate, MET, elapsed time, force/power. No average pace, no remaining time.
- **31 bytes in a single notification**, about **1 Hz** (median 991 ms), sent even while the belt is stopped. The Mac's link negotiated a large MTU, so no "More Data" fragmentation was seen.
- Observed values:
  - Speed changes in **0.1 mph steps** (0.16 km/h), so the console is set to miles.
  - Ramp angle and force on belt are `0x7FFF` (not available).
  - Energy per hour and per minute are not available.
  - Heart rate is 0 (no chest strap).
  - Average speed, pace and distance stayed **0** during the short low-speed test.
- Example (belt at 2.25 km/h, 30 s): `BE17 E100 0000 000000 0000 FF7F 0000 0000 00 0100 FFFF FF 00 14 1E00 FF7F 0000`.

**Status and training status** on start → pause: Pre-Workout → Reset → *Started by user*
→ Manual Mode (Quick Start) → *Paused by user* → Idle.

**Life Fitness proprietary stream** (A026E01D, 26 bytes, 1 Hz). Partly decoded and
not used: byte 5 = elapsed seconds; bytes 8–9 = speed in 0.01 km/h (little-endian);
byte 15 = kcal; byte 17 = MET × 10; the rest is unknown. It confirms the FTMS values.

**MTU caveat for the watch:** a 31-byte record needs an ATT MTU of at least 34. If the
watch's link stays at the default 23 (20-byte notifications), the console has to
fragment the record ("More Data") or it gets **truncated**. Both cases are handled:
fragments are merged, and truncated packets are decoded up to the first incomplete
field group (`truncatedGroup`). For the T3 a 20-byte cut still contains speed, distance
and incline; elapsed time is then calculated on the watch.

## Identifiers

| Item | UUID | Used for |
|---|---|---|
| Fitness Machine Service | `0x1826` | discovery and connection |
| Fitness Machine Feature | `0x2ACC` | read: which fields the machine supports |
| **Treadmill Data** | `0x2ACD` | **notify: the live data** |
| Training Status | `0x2AD3` | notify/read (optional) |
| Supported Speed Range | `0x2AD4` | read |
| Supported Inclination Range | `0x2AD5` | read |
| Fitness Machine Control Point | `0x2AD9` | **never used** (controls the machine) |
| Fitness Machine Status | `0x2ADA` | notify: start/stop/pause events |
| Client Characteristic Configuration | `0x2902` | descriptor written `01 00` to enable notifications |

16-bit UUIDs expand to `0000xxxx-0000-1000-8000-00805F9B34FB`.

## Advertising

An FTMS server may include Service Data for 0x1826: `Flags (uint8)` with bit 0 =
"Fitness Machine Available", then `Fitness Machine Type (uint16)` with bit 0
Treadmill, 1 Cross Trainer, 2 Step Climber, 3 Stair Climber, 4 Rower, 5 Indoor Bike.
Example: `01 01 00` = available treadmill.
If the service data is absent, any device advertising 0x1826 is treated as a
candidate (`AdvertisementRecord.looksLikeTreadmill`).

## Treadmill Data (0x2ACD)

Little-endian. `Flags (uint16)` followed by the flagged fields **in this order**:

| Bit | Field(s) | Type | Resolution / unit | Notes |
|---|---|---|---|---|
| 0 | Instantaneous Speed | uint16 | 0.01 km/h | **present when bit 0 = 0** ("More Data" is inverted) |
| 1 | Average Speed | uint16 | 0.01 km/h | |
| 2 | Total Distance | **uint24** | 1 m | |
| 3 | Inclination, Ramp Angle Setting | sint16, sint16 | 0.1 %, 0.1 ° | `0x7FFF` = not available |
| 4 | Positive, Negative Elevation Gain | uint16, uint16 | 0.1 m | |
| 5 | Instantaneous Pace | uint8 | 0.1 km/min | very coarse; we calculate pace from speed instead |
| 6 | Average Pace | uint8 | 0.1 km/min | |
| 7 | Total Energy, Energy/Hour, Energy/Minute | uint16, uint16, uint8 | kcal | `0xFFFF`/`0xFF` = not available |
| 8 | Heart Rate | uint8 | bpm | |
| 9 | Metabolic Equivalent | uint8 | 0.1 | |
| 10 | Elapsed Time | uint16 | 1 s | |
| 11 | Remaining Time | uint16 | 1 s | |
| 12 | Force on Belt, Power Output | sint16, sint16 | N, W | `0x7FFF` = not available (sent by the T3) |
| 13–15 | reserved | | | known fields still decode; reported as `unknownFlags` |

Worked example (`typical_speed_distance_incline_elapsed` fixture):

```
0C 04 | D2 04 | 9A 10 00 | 0A 00 | FF 7F | FA 05
flags=0x040C → speed, distance, inclination, elapsed
speed    0x04D2 = 1234 → 12.34 km/h
distance 0x00109A = 4250 m
incline  0x000A = 10 → 1.0 %      ramp 0x7FFF → not available
elapsed  0x05FA = 1530 s
```

### Fragmentation ("More Data")

With the default ATT MTU of 23, a notification carries at most 20 bytes, but a
full record can be 34 bytes. Servers then split a record across notifications.
Earlier fragments have bit 0 = 1 (no speed) and the last fragment carries the
speed. The apps therefore merge **per field, latest value wins**, rather than
waiting for complete records. `TreadmillDataEncoder.encodeFragmented` reproduces
this for tests.

### Decoder rules

- Empty packets, or packets without complete flags, are rejected.
- **Truncated packets**: complete leading field groups are decoded and the first incomplete group is reported (`truncatedGroup`). Because the field order is fixed, the complete groups are valid; the incomplete group is never decoded. A packet cut before its first field is rejected.
- Extra trailing bytes are tolerated and counted (`trailingByteCount`).
- Plausibility (in `MetricsEngine`, not the parser): speed above 40 km/h and incline outside −15…40 % are dropped and counted.
- A drop of more than 10 m in Total Distance means a new treadmill workout, so the session resets.

## Other characteristics

- **Fitness Machine Feature (0x2ACC):** `uint32` machine features plus `uint32` target settings. Bits used: 0 Avg Speed, 2 Total Distance, 3 Inclination, 4 Elevation Gain, 5 Pace, 9 Expended Energy, 10 Heart Rate, 12 Elapsed Time, 13 Remaining Time.
- **Supported Speed Range (0x2AD4):** min, max, increment, each `uint16` in 0.01 km/h.
- **Supported Inclination Range (0x2AD5):** min `sint16`, max `sint16`, increment `uint16`, all in 0.1 %.
- **Fitness Machine Status (0x2ADA):** op code plus parameters. `0x01` reset, `0x02` stopped (param 1) or paused (param 2) by user, `0x03` safety key, `0x04` started/resumed, `0x05` target speed (`uint16` 0.01 km/h), `0x06` target incline (`sint16` 0.1 %), `0xFF` control permission lost.
- **Training Status (0x2AD3):** flags plus status code (e.g. `0x01` Idle, `0x0D` Manual Mode).

## If the T3 turns out to be proprietary

`ProtocolIdentifier` classifies the GATT table as `ftmsTreadmill`,
`ftmsWithoutTreadmillData`, `runningSpeedAndCadence`, `proprietary` or `unknown`.
For `proprietary`, the Mac app already subscribes to every notifying vendor
characteristic and logs raw bytes. Reverse-engineering procedure:

1. Capture with the belt stopped, then at a series of single, known speed steps (e.g. 3.0 → 5.0 → 8.0 km/h, 60 s each).
2. Repeat with incline steps at constant speed.
3. Look for 16-bit fields that change with the steps (0.01 or 0.1 scaling, little or big endian).
4. Implement a separate `TreadmillProtocolAdapter` with fixtures taken from the capture.

## Sources

- Bluetooth SIG, *Fitness Machine Service 1.0* and *GATT Specification Supplement* (field definitions above).
- Life Fitness, Track Connect 2.0 console product page (FTMS statement).
