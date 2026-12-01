# Troubleshooting

## Mac app

| Symptom | Cause / fix |
|---|---|
| "Permission denied – System Settings › Privacy & Security › Bluetooth" | Enable **T3 Garmin Bridge** there and relaunch. If it is not listed, launch the `.app` (not `swift run`). |
| App "is damaged" / "cannot be opened" (CI download) | Quarantine on an unnotarized app: `xattr -dr com.apple.quarantine "T3 Garmin Bridge.app"`. |
| App will not start after unzipping the artifact | Use the `.tar.gz` inside the artifact; plain zip loses the executable bit. |
| Treadmill not in the scan list | Zwift (or the watch app) is connected to it, so it stopped advertising; close or disconnect those. Wake the console. Move closer. Turn off "FTMS only" to see every device. |
| Listed but "Treadmill Data (0x2ACD) not found" | Not an FTMS treadmill, or a proprietary protocol. Export JSON and send it: the GATT table shows what it is. |
| Connects, then *Connected – waiting for data* forever | Some consoles only send data while the belt runs; start the belt. Otherwise export and send the log. |
| Status flips to *no recent data* / reconnecting | Range or interference, or another app grabbed the treadmill. The app retries with backoff (1, 2, 4 … 30 s). |
| Distance shows **CALC** | The treadmill does not report Total Distance; the app integrates speed. Expect small differences from the console. |
| Incline shows `--` | The treadmill does not report incline in 0x2ACD. It is never invented. |

## Garmin app

| Symptom | Cause / fix |
|---|---|
| `BLE unsupported` | Device or firmware without Connect IQ BLE; check the manifest product and the API level. |
| Stuck on `Starting BLE...` | Profile registration did not complete. Restart the app. If it persists, reboot the watch (a limit of ~3 registered profiles is reported; registrations clear when apps exit). |
| `Searching...` → `Reconnecting – No FTMS treadmill found` | The treadmill is not advertising FTMS (Zwift or the Mac app is connected, console asleep), or it is not FTMS. Diagnostics "Seen n (FTMS 0)" confirms the latter. |
| `Failed: FTMS service not found` / `0x2ACD missing` | Connected device is not an FTMS treadmill. Run the Mac capture (LOCAL_TESTING step 2). |
| `Subscribe failed` / `Subscribe timeout` | The CCCD write was refused, for example if the treadmill requires bonding. Note the status code from Diagnostics and send it. |
| `NO DATA` (red) | Connected but no packet for 3 s. After 15 s the app drops the link and reconnects. |
| Values show `--` | Data is stale or not reported; this is deliberate. |
| Compiler errors on first build | Expected: the app has not been compiled yet. Send the full `monkeyc` output. |
| Simulator shows nothing over BLE | The simulator needs extra BLE hardware; use **Demo data** instead. |

## Bluetooth background

- **One connection at a time:** FTMS treadmills typically serve a single central. Zwift, the Mac app and the watch compete for it.
- **CoreBluetooth identifiers** are random per Mac. They are not the treadmill's MAC address and are not shared with the watch.
- **20-byte notifications:** larger FTMS records are split ("More Data"); both apps merge fragments.
