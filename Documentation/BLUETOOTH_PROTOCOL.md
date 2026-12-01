# Bluetooth protocol

## What is known about the Life Fitness T3 (as of 2026-12-01)

| Claim | Evidence | Confidence |
|---|---|---|
| Track Connect **2.0** console broadcasts **Bluetooth FTMS** | Life Fitness product pages: "push data over Bluetooth FTMS to … Zwift, Kinomap, Rouvy" | High for Track Connect 2.0 |
| The original Track Connect console supports FTMS | Not stated on the pages found (they list Wi-Fi, ANT+, NFC) | **Unknown** |
| Your console is Track Connect 2.0 | Unknown: "exact console revision currently unknown" | **Unknown** |
| Your T3 sends data to Zwift over Bluetooth | Your observation | Fact. It proves *a* Bluetooth data path, **not** that it is FTMS |
| Treadmill accepts only one BLE central at a time | Typical for FTMS consoles | Likely; to verify |

**Next step:** the first capture from the Mac app (Discovery → Connect & inspect →
Export JSON) answers all of these questions. Until then the FTMS path is an
assumption, which is why the app also captures vendor-specific services.

### Discovered services on the real T3

_Not yet captured._ This section will be filled in from the first diagnostic
export: advertised name, service UUIDs, FTMS service data (machine type),
GATT table, Fitness Machine Feature bits, supported speed and incline ranges,
fields actually sent in 0x2ACD, notification rate and fragmentation.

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
| 12 | Force on Belt, Power Output | sint16, sint16 | N, W | |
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

- Empty or truncated packets are **rejected as a whole** (`FTMSParseError.truncated`), so partially decoded values are never shown.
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
