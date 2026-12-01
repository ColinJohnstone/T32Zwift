# Local hardware testing

Work through the steps in order. Each step has an exact procedure and the
result to send back.

**Before every treadmill test:** close Zwift on every device (or turn off
Bluetooth on the phone or tablet running it). An FTMS treadmill usually accepts
one Bluetooth connection at a time, and an existing connection also stops it
advertising.

---

## 0. Quick native check (2 minutes, optional but valuable)

Treadmill console awake, Zwift closed. On the FR970: **Settings → Sensors &
Accessories → Add New → Search All**.

Report: is the T3 offered, and as what type? (If Garmin pairs it natively, the
native activity may be able to record it.)

## 1. Mac app smoke test (no treadmill needed)

1. Install the app ([INSTALLATION.md](INSTALLATION.md)) and launch it. Allow Bluetooth.
2. **Dashboard → Run simulator.** Pace, speed, distance, incline and elapsed should update every second under a purple SIMULATED banner.
3. **Discovery → Scan for devices.** Nearby BLE devices appear.
4. **Diagnostics** shows events; **Export JSON** saves a file.

Report: does it build and launch, does the simulator run, any crash or odd UI (screenshots welcome).

## 2. First treadmill capture (the key step)

Goal: learn exactly what the T3 advertises, which GATT services it has, and
what it sends.

1. Wake the T3 console. Belt stopped, safety key in.
2. Mac app → **Settings**: *Diagnostic logging* ON, *Subscribe to all notifying characteristics* ON.
3. **Diagnostics → Clear log.**
4. **Discovery → Scan for devices** for 20 seconds. Select the device that looks like the treadmill: an "FTMS treadmill" badge, a Life Fitness name, or the strongest signal near the console.
   - If no device shows FTMS, still select the most likely one; vendor services are captured too.
5. **Connect & inspect GATT.** Wait until the GATT tree fills in and the status reads *Connected – waiting for data* or *Connected*.
6. Treadmill protocol. Start the belt and hold each step for **60 seconds**:
   | Step | Speed | Incline |
   |---|---|---|
   | 1 | 3.0 km/h | 0 % |
   | 2 | 6.0 km/h | 0 % |
   | 3 | 9.0 km/h | 0 % |
   | 4 | 9.0 km/h | 2 % |
   | 5 | 9.0 km/h | 5 % |
   | 6 | 9.0 km/h | 0 % |
   | 7 | pause the treadmill 20 s, resume 30 s, then stop |

   Use any speeds you are comfortable with; just note what you used. Walking is fine.
7. At the end, note the **console's distance and time** (a phone photo is ideal).
8. **Diagnostics → Export JSON** and **Export CSV.**
9. Send back the JSON and CSV (attach to the Claude session, or commit to `DiagnosticCaptures/`; check the privacy note there), your speed/incline steps, and the console distance/time.

What I will do with it: run `Tools/Diagnostics/analyze_export.py`, confirm or
refute FTMS, fill in BLUETOOTH_PROTOCOL.md, add real packets as regression
fixtures, and check our distance against the console's.

## 3. Garmin proof of concept

Prerequisite: step 2 shows a standard FTMS treadmill (0x1826/0x2ACD). If it
does not, wait for the adapter work.

1. Build and install the watch app ([INSTALLATION.md](INSTALLATION.md#garmin-connect-iq-app)).
2. **Quit the Mac app** (or Disconnect) and close Zwift.
3. Wake the treadmill console. Start **T3 Bridge** on the watch, standing next to the console.
4. Watch the status line at the top. Expected sequence: `Starting BLE...` → `Searching...` → `Connecting...` → `Subscribing...` → `Waiting for data` → the device name (green).
5. Start the belt at a known speed. Pace and speed should appear and match the console.
6. Long-press **UP** (menu) → **Diagnostics**. Note *State, Seen (FTMS n), Packets ok/bad, Flags, Last, Event*.

Record and send back:

| Check | Result |
|---|---|
| App launches | |
| Highest status reached | |
| Diagnostics "Seen … (FTMS n)" | |
| Packets ok / bad after 1 min | |
| Speed matches console? | |
| Distance after 5 min vs console | |
| Behaviour after turning the console off and on | |
| Any error text | |

If it fails: the Diagnostics screen text plus a photo is the most useful thing to send.

## 4. Watch app without the treadmill

- **Demo mode:** menu → *Demo data*. Shows the simulated workout labelled DEMO DATA. Works in the Connect IQ simulator too.
- **Simulated BLE treadmill:** Mac app → Settings → **Start simulated treadmill**. The Mac advertises as an FTMS treadmill named "T3 SIM"; start T3 Bridge on the watch and it should connect and stream. This tests the watch's BLE code end-to-end without the T3.

## 5. Garmin unit tests (Connect IQ simulator)

```bash
monkeyc -d fr970 -f Garmin/T3GarminBridge/monkey.jungle -o /tmp/t3-test.prg -y developer_key.der --unit-test
connectiq &                         # start the simulator
monkeydo /tmp/t3-test.prg fr970 -t  # runs the (:test) functions
```

In VS Code, **Monkey C: Run Tests** does the same. All five tests should PASS,
including `ftmsSharedFixtureVectors`, which checks the 19 shared FTMS vectors.

## 6. Endurance (Phase 7)

30-minute and 60-minute sessions with speed and incline changes. Compare final
distance and time with the console and with Zwift; note any drop-outs and
whether reconnects recover on their own.
