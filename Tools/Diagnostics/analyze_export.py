#!/usr/bin/env python3
"""Analyse a diagnostic export from the Mac app (or the mock treadmill).

Produces a Markdown report answering the Phase 2/3 questions:
  * Does the treadmill advertise FTMS? As a treadmill?
  * What GATT services/characteristics does it expose (incl. vendor ones)?
  * Which protocol does it speak (FTMS / RSC / proprietary)?
  * Which Treadmill Data fields does it actually send, how often, fragmented or not?
  * Are there decode errors, distance resets, gaps?

Usage:
  python3 Tools/Diagnostics/analyze_export.py DiagnosticCaptures/t3-capture.json
  python3 Tools/Diagnostics/analyze_export.py capture.json -o report.md
"""
import argparse
import collections
import datetime as dt
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "PacketDecoder"))
import ftms  # noqa: E402


def _ts(s: str) -> dt.datetime:
    return dt.datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%fZ")


def identify_protocol(services: list) -> str:
    by_uuid = {ftms.normalize_uuid(s["uuid"]): s for s in services}
    if "1826" in by_uuid:
        chars = [ftms.normalize_uuid(c["uuid"]) for c in by_uuid["1826"]["characteristics"]]
        if "2ACD" in chars:
            return "FTMS treadmill (0x1826 with Treadmill Data 0x2ACD)"
        return "FTMS without Treadmill Data: " + ", ".join(chars)
    if "1814" in by_uuid:
        return "Running Speed and Cadence (0x1814)"
    vendor = [u for u in by_uuid if len(u) != 4]
    notifying = [ftms.normalize_uuid(c["uuid"]) for u in vendor for c in by_uuid[u]["characteristics"]
                 if {"notify", "indicate"} & set(c["properties"])]
    if vendor and notifying:
        return "PROPRIETARY: vendor services " + ", ".join(vendor) + "; notifying " + ", ".join(notifying)
    return "UNKNOWN"


def analyse(export: dict) -> str:
    L = []
    w = L.append
    w("# T3 diagnostic capture analysis\n")
    if export.get("isSimulated"):
        w("> **SIMULATED DATA.** This export was produced by a simulator, not by a real treadmill. "
          "Nothing below says anything about the Life Fitness T3.\n")
    w(f"- Tool: `{export.get('tool')}` {export.get('appVersion')}, schema {export.get('schemaVersion')}")
    w(f"- Exported: {export.get('exportedAt')} on `{export.get('host')}`")
    if export.get("notes"):
        w(f"- Notes: {export['notes']}")
    w("")

    # ---- Advertising
    w("## 1. Advertising (scan results)\n")
    devices = export.get("devices", [])
    ftms_devices = []
    if not devices:
        w("_No scan results in this export._\n")
    else:
        w("| Name | RSSI | Services | FTMS service data | Manufacturer data | Connectable |")
        w("|---|---|---|---|---|---|")
        for d in sorted(devices, key=lambda d: -d.get("rssi", -999)):
            adv = d.get("advertisement", {})
            svcs = [ftms.normalize_uuid(u) for u in adv.get("serviceUUIDs", [])]
            sd = {ftms.normalize_uuid(k): v for k, v in (adv.get("serviceDataHex") or {}).items()}
            ftms_sd = ""
            if "1826" in sd:
                try:
                    a = ftms.parse_advertisement_service_data(ftms.hex_to_bytes(sd["1826"]))
                    ftms_sd = f"{'/'.join(a['machineTypes']) or 'none'}; available={a['fitnessMachineAvailable']}"
                except ftms.FTMSParseError as e:
                    ftms_sd = f"bad: {e}"
            if "1826" in svcs or "1826" in sd:
                ftms_devices.append(d)
            name = d.get("name") or adv.get("localName") or "(no name)"
            mfr = adv.get("manufacturerDataHex") or ""
            mfr_text = f"company 0x{int(mfr[2:4] + mfr[0:2], 16):04X}, data {mfr[4:] or '-'}" if len(mfr) >= 4 else "-"
            w(f"| {name} | {d.get('rssi')} | {', '.join(svcs) or '-'} | {ftms_sd or '-'} | {mfr_text} | {adv.get('isConnectable')} |")
        w("")
    # Exports from app 0.1.0 could miss service data that arrived in a second advertising
    # packet; the scan log line still records it.
    logged = [e.get("message", "") for e in export.get("events", [])
              if e.get("kind") == "scan" and "FTMS advertiser:" in (e.get("message") or "")]
    for msg in logged:
        w(f"- Scan log: {msg}")
        if not ftms_devices:
            ftms_devices.append({"name": msg.split("FTMS advertiser:")[1].split(" service data")[0].strip()})
    if logged:
        w("")
    w(f"**FTMS advertisers found: {len(ftms_devices)}** "
      f"({', '.join((d.get('name') or '?') for d in ftms_devices) or 'none'})\n")

    # ---- GATT
    w("## 2. GATT database of the connected device\n")
    cd = export.get("connectedDevice")
    services = []
    if not cd:
        w("_No device was connected in this capture, so the GATT table is unknown._\n")
    else:
        services = cd.get("services", [])
        w(f"Device: **{cd.get('name')}**\n")
        for s in services:
            su = ftms.normalize_uuid(s["uuid"])
            w(f"- Service `{su}` {ftms.uuid_name(su) or '(vendor-specific)'}")
            for c in s.get("characteristics", []):
                cu = ftms.normalize_uuid(c["uuid"])
                val = ""
                if c.get("valueHex"):
                    desc = ftms.describe(cu, ftms.hex_to_bytes(c["valueHex"]))
                    val = f" = `{c['valueHex']}`" + (f" → {desc}" if desc else "")
                w(f"  - `{cu}` {ftms.uuid_name(cu) or '(vendor-specific)'} [{', '.join(c.get('properties', []))}]{val}")
        if cd.get("deviceInformation"):
            w("\nDevice Information: " + ", ".join(f"{ftms.uuid_name(k) or k}: {v}"
                                                 for k, v in cd["deviceInformation"].items()))
        w("")
    protocol = identify_protocol(services) if services else "UNKNOWN (no GATT table)"
    w(f"## 3. Protocol identification\n\n**{protocol}**\n")

    # ---- Packets
    w("## 4. Treadmill Data notifications (0x2ACD)\n")
    events = export.get("events", [])
    td = [e for e in events if e.get("kind") == "notification" and ftms.normalize_uuid(e.get("characteristic") or "") == "2ACD"]
    if not td:
        w("_No Treadmill Data notifications captured._\n")
    else:
        truncated = collections.Counter()
        flags_hist = collections.Counter()
        field_presence = collections.Counter()
        lengths = collections.Counter()
        errors = []
        decoded = []
        for e in td:
            data = ftms.hex_to_bytes(e["hex"] or "")
            lengths[len(data)] += 1
            try:
                p = ftms.parse_treadmill_data(data)
            except ftms.FTMSParseError as err:
                errors.append((e["timestamp"], e["hex"], str(err)))
                continue
            flags_hist[p["flags"]] += 1
            if p["truncated"]:
                truncated[p["truncated"]] += 1
            for k in ftms.TREADMILL_FIELDS:
                if p[k] is not None:
                    field_presence[k] += 1
            decoded.append((_ts(e["timestamp"]), p))

        times = [t for t, _ in decoded]
        duration = (times[-1] - times[0]).total_seconds() if len(times) > 1 else 0
        w(f"- Notifications: **{len(td)}** over {duration:.0f} s "
          f"(≈ {len(td) / duration:.2f}/s)" if duration else f"- Notifications: **{len(td)}**")
        w(f"- Decode errors: **{len(errors)}**")
        if truncated:
            w(f"- **Truncated packets: {sum(truncated.values())}** (first incomplete group: "
              + ", ".join(f"{g}×{n}" for g, n in truncated.most_common()) + ") – link MTU too small for the record")
        w(f"- Payload lengths: {dict(sorted(lengths.items()))}")
        frag = sum(1 for _, p in decoded if p["moreData"])
        w(f"- Fragments with More Data=1: {frag} "
          f"({'treadmill splits records across notifications' if frag else 'records arrive whole'})")
        w("- Flags seen: " + ", ".join(f"`0x{f:04X}`×{n}" for f, n in flags_hist.most_common()))
        w("- Fields present (count): " + ", ".join(f"{k} {n}" for k, n in field_presence.most_common()))
        gaps = [(times[i - 1], (times[i] - times[i - 1]).total_seconds())
                for i in range(1, len(times)) if (times[i] - times[i - 1]).total_seconds() > 3]
        w(f"- Gaps > 3 s: {len(gaps)}" + (" — " + ", ".join(f"{g:.1f}s at {t:%H:%M:%S}" for t, g in gaps[:10]) if gaps else ""))
        if len(times) > 2:
            intervals = [(times[i] - times[i - 1]).total_seconds() for i in range(1, len(times))]
            w(f"- Median interval between notifications: {statistics.median(intervals) * 1000:.0f} ms")

        speeds = [p["instantaneousSpeedKmh"] for _, p in decoded if p["instantaneousSpeedKmh"] is not None]
        inclines = [p["inclinationPercent"] for _, p in decoded if p["inclinationPercent"] is not None]
        dists = [p["totalDistanceMeters"] for _, p in decoded if p["totalDistanceMeters"] is not None]
        if speeds:
            w(f"- Speed: min {min(speeds):.2f}, max {max(speeds):.2f}, last {speeds[-1]:.2f} km/h")
        if inclines:
            w(f"- Incline: min {min(inclines):.1f}, max {max(inclines):.1f}, last {inclines[-1]:.1f} %")
        else:
            w("- Incline: **not reported** (the watch must show it as unavailable)")
        if dists:
            resets = sum(1 for i in range(1, len(dists)) if dists[i] + 10 < dists[i - 1])
            w(f"- Distance: first {dists[0]} m, last {dists[-1]} m, resets {resets}")
        speed_pts = [(t, p["instantaneousSpeedKmh"]) for t, p in decoded if p["instantaneousSpeedKmh"] is not None]
        integrated = sum((speed_pts[i][1] + speed_pts[i - 1][1]) / 2 / 3.6 * (speed_pts[i][0] - speed_pts[i - 1][0]).total_seconds()
                         for i in range(1, len(speed_pts)) if (speed_pts[i][0] - speed_pts[i - 1][0]).total_seconds() <= 5)
        if speed_pts:
            moved = (dists[-1] - dists[0]) if dists else None
            w(f"- Distance integrated from speed: {integrated:.1f} m"
              + (f" vs treadmill-reported change {moved} m" if moved is not None else ""))
            if moved == 0 and 0 < integrated < 16.1:
                w("  (under 0.01 mi = 16.09 m: consistent with a console counting in 0.01-mile steps – needs a longer run to confirm)")
            elif moved == 0 and integrated >= 250:
                w("  (**treadmill distance never moved** – apps fall back to calculated distance)")
        else:
            w("- Distance: **not reported** (apps will integrate speed and mark distance as calculated)")
        if errors:
            w("\nDecode errors (first 10):\n")
            for t, h, m in errors[:10]:
                w(f"- {t} `{h}`: {m}")
        w("")

    # ---- Other characteristics (vendor reverse engineering material)
    other = collections.defaultdict(list)
    for e in events:
        if e.get("kind") == "notification" and e.get("characteristic"):
            cu = ftms.normalize_uuid(e["characteristic"])
            if cu != "2ACD":
                other[cu].append(e)
    if other:
        w("## 5. Other notifying characteristics\n")
        for cu, evs in other.items():
            w(f"- `{cu}` {ftms.uuid_name(cu) or '(vendor-specific)'}: {len(evs)} notifications; samples: "
              + ", ".join(f"`{e['hex']}`" + (f" ({e['decoded']})" if e.get("decoded") else "") for e in evs[:5]))
        w("")

    mtu = [e.get("message") for e in events if "ATT MTU" in (e.get("message") or "")]
    if mtu:
        w("## Link\n")
        for m in mtu:
            w(f"- {m}")
        w("")

    errs = [e for e in events if e.get("kind") == "error"]
    if errs:
        w("## 6. Errors logged by the app\n")
        for e in errs[:20]:
            w(f"- {e['timestamp']}: {e.get('message')}")
        w("")

    # ---- Verdict
    w("## Verdict\n")
    if export.get("isSimulated"):
        w("- Simulated capture: pipeline check only.")
    if protocol.startswith("FTMS treadmill"):
        w("- Standard FTMS treadmill confirmed. Direct Garmin connection (Phase 5) can use the standard profile: "
          "service 0x1826, notify on 0x2ACD.")
    elif protocol.startswith("PROPRIETARY"):
        w("- Proprietary protocol: a separate protocol adapter is required; capture notifications while changing "
          "speed and incline one step at a time to map the bytes.")
    elif not services:
        w("- Connect to the treadmill in the Mac app and export again; the GATT table is required.")
    return "\n".join(L) + "\n"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("export", help="diagnostic export JSON")
    ap.add_argument("-o", "--output", help="write Markdown report here (default stdout)")
    args = ap.parse_args(argv)
    with open(args.export) as f:
        export = json.load(f)
    report = analyse(export)
    if args.output:
        with open(args.output, "w") as f:
            f.write(report)
    else:
        sys.stdout.write(report)
    return 0


if __name__ == "__main__":
    sys.exit(main())
