# Step-by-step: Mac, treadmill and watch

Do the parts in order. Part 2 (the treadmill capture) is the most important:
it tells us whether the T3 speaks standard FTMS, and everything else depends on that.

| Part | What | Time | Needs |
|---|---|---|---|
| 1 | Get the Mac app running | 15 min | Mac |
| 2 | Capture the treadmill's Bluetooth data | 25 min | Mac + treadmill |
| 3 | Send me the results | 5 min | |
| 4 | Quick native check on the watch | 2 min | watch + treadmill |
| 5 | Install the Garmin tools, build the watch app | 45 min, once | Mac + Garmin account |
| 6 | Test the watch app (demo → simulated treadmill → real T3) | 30 min | Mac + watch + treadmill |

**Safety:** keep the Mac off the treadmill on a stable surface. Change speed
and incline only with the console. Don't touch the laptop while the belt is
moving. Keep the safety key clipped on. Walking speeds are fine for every test.

---

## No-watch-app option: the Mac as a Garmin foot pod

The Mac reads the treadmill and re-broadcasts speed and distance as a standard
Bluetooth **foot pod** called **T3 Footpod**. The watch pairs it like any sensor,
and Garmin's own **Treadmill / Indoor Run** activity shows and records the pace
and distance. No Garmin tools or watch app are needed.

Limits:
- The Mac must stay on, lid open, near the treadmill for the whole run. The app keeps it from sleeping.
- No incline: the foot-pod format has no incline field.
- Cadence is sent as 0, because the treadmill doesn't measure it.
- It's not yet confirmed that the FR970 pairs Bluetooth foot pods; your first test will show.

**One-time pairing**
1. Mac app (0.3.0 or newer) → **Dashboard → Connect to treadmill**, then wait for live speed.
2. Turn on **Send to Garmin as a foot pod**. Status: *Advertising as "T3 Footpod"*.
3. Watch: **hold UP → Settings → Sensors & Accessories → Add New → Foot Pod** (or **Search All**) → pick **T3 Footpod**.
4. In the watch's sensor settings for T3 Footpod, set **Speed** and **Distance** to **Indoor** (or *Always*), and leave the calibration factor at 100 %.

**Every run**
1. Open the Mac app → **Connect to treadmill** → turn on the foot pod.
2. Watch: start **Treadmill** (or Indoor Run). The foot pod connects automatically and the Mac status changes to *Watch connected – sending … km/h*.
3. Run. Afterwards, Garmin may offer to "calibrate" the treadmill distance; the foot-pod distance should already match, so you can skip that.

If it doesn't pair, take a photo of the watch screen and copy the Mac app's Diagnostics log, then send both.

**Zwift at the same time (v0.4.0+)**

The same relay can also act as an FTMS treadmill for Zwift running on **another
device** (iPad, Apple TV, iPhone). It forwards the T3's own data, including incline.
1. On the Dashboard relay card, tick **Also act as a treadmill for Zwift**.
2. In Zwift's pairing screen, under **Run speed**, pick **T3 Footpod** instead of the treadmill itself. The treadmill stays connected to the Mac only.
3. The relay card shows *Watch: sending … · Zwift: connected*.

**Zwift on this same Mac (v0.5.0+)**

The relay can't reach Zwift on the same Mac, because a Mac cannot connect to its
own Bluetooth broadcast. Instead, both apps **share** the treadmill connection:
macOS owns the Bluetooth link, so two apps can use it at once.
1. Leave the relay's Zwift box **unticked**.
2. Start **Zwift first** and pair the treadmill under **Run speed** as usual.
3. Then, in T3 Garmin Bridge, click **Connect to treadmill**. Once Zwift is connected, the treadmill stops advertising, so the app finds it through the connection Zwift already holds. The Diagnostics log says *already connected by another app – sharing that connection*.
4. Turn on the relay for the watch as usual.

The order matters: if T3 Garmin Bridge connects first, Zwift may not find the
treadmill, because Zwift probably only looks for devices that are advertising.

## Incline on the watch: the "T3 Incline" data field (v0.6.0+)

Garmin's Treadmill activity can't take incline from a sensor, so a small Connect IQ
**data field** adds it. It's a tile inside the native Treadmill screen (not a separate
app). It reads incline from the Mac relay and records it into the activity, where
Garmin Connect charts it as "Treadmill Incline".

Build it once with the Garmin tools (Part 5 has the install steps), the same way as the watch app:
1. VS Code → **File → Open Folder** → `T32Zwift-main/Garmin/T3InclineField` (download a fresh ZIP first).
2. **⌘⇧P → Monkey C: Build for Device → Forerunner 970**. This makes `T3InclineField.prg`.
3. Copy it with OpenMTP to **GARMIN → APPS** on the watch.
4. On the watch: start (or edit) the **Treadmill** activity → **hold UP → Treadmill Settings → Data Screens** → pick a screen → choose a field → **Connect IQ → T3 Incline**.

Use it:
1. Mac app 0.6.0+: connect to the treadmill and turn the relay on (as for the foot pod).
2. Start Treadmill on the watch. The tile shows *BLE → Search → Link*, then the incline (e.g. `2.0%`). The relay card on the Mac shows *Incline field: connected*.

Tile messages: `Search` = looking for "T3 Footpod"; `Link` = connecting; `Retry` = will try again in 5 s;
`No data` = connected, but no update for 3 s.

**Untested risk:** the watch is already connected to the Mac as a foot pod, and I
don't know yet whether Garmin lets a data field use that same Mac at the same time.
If the tile stays on `Search`/`Link`/`Retry`, tell me, and include whether the foot pod
still works.

## Part 1: Get the Mac app running

1. On your Mac, sign in to GitHub and open **https://github.com/ColinJohnstone/T32Zwift/actions**.
2. Click the newest **CI** run with a green ✓.
3. Scroll to **Artifacts** and click **T3GarminBridge-macOS**. A zip downloads.
4. In **Downloads**, double-click the zip (Safari may already have unzipped it), then double-click **T3GarminBridge-macOS.tar.gz**. **T3 Garmin Bridge.app** appears.
5. Allow the app to open. It is not notarized by Apple, so macOS blocks it the first time.
   - **Easiest:** open **Terminal** (⌘-Space, type *Terminal*), type `xattr -dr com.apple.quarantine ` (with a space at the end), drag the app onto the Terminal window, and press **Return**.
   - **Without Terminal (macOS 15):** double-click the app, then **Done**, then **System Settings → Privacy & Security**, scroll down, then **Open Anyway** and confirm.
   - **Without Terminal (macOS 13/14):** right-click the app, then **Open → Open**.
6. Optional: drag the app into **Applications**. Then open it.
7. Click **Allow** when it asks to use Bluetooth. If you missed it: **System Settings → Privacy & Security → Bluetooth**, turn on *T3 Garmin Bridge*, reopen the app.
8. **Smoke test:** sidebar **Dashboard → Run simulator**. Pace, speed, distance, incline and time should update every second under a purple *SIMULATED* banner. Click **Stop simulator**.
9. **Quit the app (⌘Q)** so the real capture starts clean.

> Building from source instead (developers): install Xcode Command Line Tools
> (`xcode-select --install`), then `git clone https://github.com/ColinJohnstone/T32Zwift.git`,
> `cd T32Zwift/macOS/T3GarminBridge`, `./Scripts/build-app.sh`, `open "build/T3 Garmin Bridge.app"`.
> (`swift test` additionally needs the full Xcode app.)

## Part 2: Capture the treadmill (most important)

**Before you start**

- Quit **Zwift**, and turn **Bluetooth off** on the phone, tablet or Apple TV that runs it. The treadmill accepts one connection at a time and is invisible while something is connected.
- Put the Mac within about 3 m of the console, plugged in.
- Wake the T3 console. Safety key on, belt stopped.

**Capture**

1. Open **T3 Garmin Bridge**. In **Settings**, check that *Diagnostic logging* and *Subscribe to all notifying characteristics* are **on** (they are by default).
2. **Diagnostics → Clear log.**
3. **Discovery → Scan for devices.** Wait 20–30 seconds.
4. Find the treadmill. It will have a green **FTMS treadmill** badge, a Life Fitness / Track Connect-like name, or the strongest signal (most bars). Tick **FTMS only** to filter the list.
   - Not there? Press **Go / Quick Start** on the console and scan again.
   - Nothing has an FTMS badge? Untick *FTMS only* and pick the strongest unknown device near the console. Still continue.
   - Take a screenshot of the list (⌘⇧3).
5. Select it, then **Connect & inspect GATT**. Wait about 10 seconds; the GATT service list fills in.
   - Expected status: **Connected – waiting for data**, which becomes **Connected** when data flows.
   - **Connected – inspecting (not a standard FTMS treadmill)** is also fine. Carry on; the app records the treadmill's own data format.
   - Screenshot the right-hand panel.
6. Step onto the treadmill and run this protocol, about **60 seconds per step**, using the console:

   | Step | Speed | Incline |
   |---|---|---|
   | 1 | ≈ 3 km/h (2 mph) | 0 % |
   | 2 | ≈ 6 km/h (3.5 mph) | 0 % |
   | 3 | ≈ 9 km/h (5.5 mph) | 0 % |
   | 4 | same speed | 2 % |
   | 5 | same speed | 5 % |
   | 6 | same speed | 0 % |
   | 7 | **Pause** 20 s → **Resume** 30 s → **Stop / end workout** | |

   Write down the exact values you used, and roughly what time you started.
7. Photograph the console's **distance and time** at the end.
8. **Diagnostics → Export JSON**, save to Desktop. Then **Export CSV**.
9. **Dashboard → Disconnect**, then quit the app.

## Part 3: Send me the results

- **Upload to GitHub:** open https://github.com/ColinJohnstone/T32Zwift/tree/main/DiagnosticCaptures → **Add file → Upload files** → drag in the JSON and CSV → **Commit changes**. The repo is public, but the files contain only the treadmill's Bluetooth data. The app leaves out serial numbers, your Mac's name, and nearby phones and headphones.
- Or attach the files in the Claude chat.
- Also tell me: the speeds and inclines you used, the console distance and time (photo), the screenshots, and anything odd.

I then run `Tools/Diagnostics/analyze_export.py`, confirm (or rule out) FTMS,
check our distance against the console's, and turn real packets into test fixtures.

## Part 4: Quick native check on the watch (2 minutes)

With Zwift and the Mac app closed and the console awake, on the Forerunner 970:
**hold UP (Menu) → Settings → Sensors & Accessories → Add New → Search All**.

Tell me whether the T3 appears and what type Garmin calls it. **Don't pair it.**
If you did, remove it afterwards (select it → **Remove**) so the watch doesn't
hold the treadmill's single connection.

## Part 5: Install the Garmin tools and build the watch app (once)

1. Install **Visual Studio Code**: https://code.visualstudio.com
2. Install the **Connect IQ SDK Manager**: https://developer.garmin.com/connect-iq/sdk/ → macOS download → open it → **sign in with your Garmin account**.
   - **SDK** tab: download the latest SDK and click **Use as Current SDK**.
   - **Devices** tab: search **Forerunner 970**, then download it.
3. VS Code → Extensions (⌘⇧X) → search **Monkey C** → install the one published by **Garmin**.
4. ⌘⇧P → **Monkey C: Verify Installation**.
5. ⌘⇧P → **Monkey C: Generate a Developer Key**. Save it outside the project, e.g. `Documents/garmin/developer_key`. Never share or commit it.
6. Get the code: on the GitHub repo page, **Code → Download ZIP**, then unzip it (folder `T32Zwift-main`).
7. VS Code → **File → Open Folder…** → `T32Zwift-main/Garmin/T3GarminBridge`.
8. **Compile and run the unit tests:** ⌘⇧P → **Monkey C: Run Tests**, then choose Forerunner 970. The simulator opens and runs 5 tests.
   - **Expect compile errors the first time.** I couldn't compile the watch code in the cloud. Open **View → Problems** (and **Output**), copy everything, and send it to me. I'll fix the code; you download the ZIP again.
9. **Build for the watch:** ⌘⇧P → **Monkey C: Build for Device** → Forerunner 970 → choose an output folder. You get **T3GarminBridge.prg**.
10. **Copy it to the watch:**
    - Quit **Garmin Express** if it's running.
    - Install **OpenMTP** (https://openmtp.ganeshrvel.com); Macs need it to see newer Garmin watches.
    - Connect the watch by USB, open OpenMTP, and on the device side open **GARMIN → APPS**. Drag **T3GarminBridge.prg** in.
    - Unplug the watch.
11. On the watch: from the watch face press **START**, then scroll the Activities & Apps list to **T3 Bridge**. If it's missing, go to the bottom of the list → **Add** / **Edit** and add it.

Search "Monkey C" in the command palette if a command name differs slightly in your version.

## Part 6: Test the watch app

Watch buttons: **START** (top right) toggles km/mi · **hold UP** (middle left) opens the menu · **BACK** (bottom right) exits.

**A. Demo (works anywhere).** Open T3 Bridge → hold UP → **Demo data**. A purple *DEMO DATA* label appears and values update every second. Hold UP → **Stop demo**.

**B. Mac pretending to be the treadmill (checks the watch's Bluetooth without the T3).**
1. Mac app → **Settings → Start simulated treadmill**. Status: *Advertising as "T3 SIM"*.
2. Watch: open T3 Bridge (or hold UP → **Reconnect**). Expected: *Searching… → Connecting… → Subscribing… → Waiting for data → T3 SIM* in green, with pace updating.
3. Then **Stop simulated treadmill and quit the Mac app.** Otherwise the watch may connect to *T3 SIM* instead of the real treadmill.

**C. The real T3.** FTMS was confirmed from the first capture, so this test is next.
1. Zwift off (Bluetooth off on its device). Mac app quit.
2. Wake the console. Stand next to it and open **T3 Bridge**.
3. Expected status sequence: *Starting BLE… → Searching… → Connecting… → Subscribing… → Waiting for data →* the treadmill's name in **green**.
4. Start the belt. Check pace and speed against the console.
5. After 5 minutes, compare distance with the console.
6. Hold UP → **Diagnostics**. Take a photo. Key lines:
   - **Match**: how the treadmill was recognised (e.g. *FTMS service data*, *name*).
   - **Pkts ok/bad/cut**: *cut* > 0 means the watch link truncates the T3's 31-byte packets. The app still shows speed, distance and incline; elapsed time is then calculated.
   - **Len**: bytes per packet. 31 = full record; 20 = truncated by a small link MTU.
   - **Dist**: *treadmill* or *calc*. *calc (T3 stuck)* means the T3's distance never moved.
7. Reconnection test: switch the console off and on (or step about 10 m away and come back). Expected: *NO DATA* (red) → *Reconnecting* → back to green on its own.
8. Press **BACK** to exit (this releases the treadmill).

Send me this:

| Check | Result |
|---|---|
| App launches | |
| Highest status reached | |
| Diagnostics "Seen … (FTMS n)" | |
| Packets ok / bad after 1 min | |
| Speed matches console? | |
| Distance after 5 min vs console | |
| Reconnects after console off/on? | |
| Any error text (photo) | |

## Part 7: Later (endurance)

30- and 60-minute sessions with speed and incline changes. Compare final
distance and time with the console (and with Zwift on another day). Note any
drop-outs and whether reconnection recovers on its own.

## Garmin unit tests from the command line (optional)

```bash
monkeyc -d fr970 -f Garmin/T3GarminBridge/monkey.jungle -o /tmp/t3-test.prg -y ~/Documents/garmin/developer_key --unit-test
connectiq &
monkeydo /tmp/t3-test.prg fr970 -t
```
