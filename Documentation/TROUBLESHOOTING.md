# Troubleshooting

## Mac app

| Symptom | Cause / fix |
|---|---|
| "Permission denied – System Settings › Privacy & Security › Bluetooth" | Enable **T3 Garmin Bridge** there and relaunch. If it is not listed, launch the `.app` (not `swift run`). |
| App "is damaged" / "cannot be opened" / "Apple could not verify…" (CI download) | Quarantine on an unnotarized app: `xattr -dr com.apple.quarantine "T3 Garmin Bridge.app"`. On macOS 15 you can also use **System Settings → Privacy & Security → Open Anyway**; right-click → Open no longer works there. |
| App will not start after unzipping the artifact | Use the `.tar.gz` inside the artifact; plain zip loses the executable bit. |
| Treadmill not in the scan list | Zwift (or the watch app) is connected to it, so it stopped advertising; close or disconnect those. Wake the console. Move closer. Turn off "FTMS only" to see every device. |
| Status **Connected – inspecting (not a standard FTMS treadmill)** | The device has no Treadmill Data (0x2ACD). The app stays connected and records every notification so a proprietary protocol can be decoded. Run the capture protocol anyway, then Export JSON and send it. |
| Connects, then *Connected – waiting for data* forever | Some consoles only send data while the belt runs; start the belt. Otherwise export and send the log. |
| Status flips to *no recent data* / reconnecting | Range or interference, or another app grabbed the treadmill. The app retries with backoff (1, 2, 4 … 30 s). |
| Distance shows **CALC** | The treadmill does not report Total Distance; the app integrates speed. Expect small differences from the console. |
| Incline shows `--` | The treadmill does not report incline in 0x2ACD. It is never invented. |

## Garmin app

| Symptom | Cause / fix |
|---|---|
| Watch connects to **T3 SIM** instead of the treadmill | The Mac's simulated treadmill is still advertising: Mac app → Settings → Stop simulated treadmill, or quit the app. |
| `BLE unsupported` | Device or firmware without Connect IQ BLE; check the manifest product and the API level. |
| Stuck on `Starting BLE...` | Profile registration did not complete. Restart the app. If it persists, reboot the watch (a limit of ~3 registered profiles is reported; registrations clear when apps exit). |
| `Searching...` → `Reconnecting – No FTMS treadmill found` | The treadmill is not advertising FTMS (Zwift or the Mac app is connected, console asleep), or it is not FTMS. Diagnostics "Seen n (FTMS 0)" confirms the latter. |
| `Failed: FTMS service not found` / `0x2ACD missing` | Connected device is not an FTMS treadmill. Run the Mac capture (LOCAL_TESTING step 2). |
| `Subscribe failed` / `Subscribe timeout` | The CCCD write was refused, for example if the treadmill requires bonding. Note the status code from Diagnostics and send it. |
| `NO DATA` (red) | Connected but no packet for 3 s. After 15 s the app drops the link and reconnects. |
| Diagnostics `Pkts ok/bad/cut` shows **cut** > 0, `Len: 20` | The watch's Bluetooth link carries 20-byte notifications and the T3's 31-byte records arrive truncated. Speed, distance and incline are still decoded; elapsed time is calculated on the watch. Nothing to fix. |
| `Searching...` forever, Diagnostics `Seen n (cand 0)` | Nothing looked like a treadmill. Check `Names:` for "Treadmill". If it's missing, the console is asleep or another app is connected to it. |
| Values show `--` | Data is stale or not reported; this is deliberate. |
| Compiler errors on first build | Expected: the watch app could not be compiled in the cloud. Copy everything from VS Code's **Problems** and **Output** panels and send it. |
| Simulator shows nothing over BLE | The simulator needs extra BLE hardware; use **Demo data** instead. |

## Bluetooth background

- **One connection at a time:** FTMS treadmills typically serve a single central. Zwift, the Mac app and the watch compete for it.
- **CoreBluetooth identifiers** are random per Mac. They are not the treadmill's MAC address and are not shared with the watch.
- **20-byte notifications:** larger FTMS records are split ("More Data"); both apps merge fragments.
