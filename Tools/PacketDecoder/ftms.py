"""Reference FTMS decoder (Python 3, standard library only).

Written independently of the Swift decoder so the two cross-check each other:
both must agree with Shared/TestFixtures/ftms_fixtures.json.

Reference: Bluetooth SIG Fitness Machine Service 1.0, section 4.9 (Treadmill Data).
"""
from __future__ import annotations

import struct

# 16-bit SIG UUIDs (uppercase, no 0x) -> names
UUID_NAMES = {
    "1800": "Generic Access", "1801": "Generic Attribute", "180A": "Device Information",
    "180D": "Heart Rate", "180F": "Battery Service", "1814": "Running Speed and Cadence",
    "1826": "Fitness Machine Service",
    "2A00": "Device Name", "2A01": "Appearance", "2A05": "Service Changed", "2A19": "Battery Level",
    "2A24": "Model Number String", "2A25": "Serial Number String", "2A26": "Firmware Revision String",
    "2A27": "Hardware Revision String", "2A28": "Software Revision String", "2A29": "Manufacturer Name String",
    "2A37": "Heart Rate Measurement", "2A50": "PnP ID", "2A53": "RSC Measurement",
    "FE59": "Nordic Secure DFU Service",
    "2ACC": "Fitness Machine Feature", "2ACD": "Treadmill Data", "2ACE": "Cross Trainer Data",
    "2ACF": "Step Climber Data", "2AD0": "Stair Climber Data", "2AD1": "Rower Data",
    "2AD2": "Indoor Bike Data", "2AD3": "Training Status", "2AD4": "Supported Speed Range",
    "2AD5": "Supported Inclination Range", "2AD6": "Supported Resistance Level Range",
    "2AD7": "Supported Heart Rate Range", "2AD8": "Supported Power Range",
    "2AD9": "Fitness Machine Control Point", "2ADA": "Fitness Machine Status",
    "2902": "Client Characteristic Configuration",
}

SIG_BASE_SUFFIX = "-0000-1000-8000-00805F9B34FB"

TREADMILL_FIELDS = [
    "instantaneousSpeedKmh", "averageSpeedKmh", "totalDistanceMeters", "inclinationPercent",
    "rampAngleDegrees", "positiveElevationGainMeters", "negativeElevationGainMeters",
    "instantaneousPaceKmPerMin", "averagePaceKmPerMin", "totalEnergyKcal", "energyPerHourKcal",
    "energyPerMinuteKcal", "heartRateBpm", "metabolicEquivalent", "elapsedTimeSeconds",
    "remainingTimeSeconds", "forceOnBeltNewtons", "powerOutputWatts",
]

KNOWN_FLAGS_MASK = 0x1FFF


def normalize_uuid(uuid: str) -> str:
    u = uuid.upper()
    if u.startswith("0X"):
        u = u[2:]
    if len(u) == 36 and u.startswith("0000") and u.endswith(SIG_BASE_SUFFIX):
        return u[4:8]
    return u


def uuid_name(uuid: str) -> str | None:
    return UUID_NAMES.get(normalize_uuid(uuid))


def hex_to_bytes(text: str) -> bytes:
    t = text.strip().lower()
    if t.startswith("0x"):
        t = t[2:]
    for ch in " :-<>\n\t":
        t = t.replace(ch, "")
    return bytes.fromhex(t)


class FTMSParseError(ValueError):
    """kind is 'empty' or 'truncated'."""

    def __init__(self, kind: str, message: str):
        super().__init__(message)
        self.kind = kind


class _Reader:
    def __init__(self, data: bytes):
        self.data = bytes(data)
        self.offset = 0

    @property
    def remaining(self) -> int:
        return len(self.data) - self.offset

    def _take(self, n: int, field: str) -> bytes:
        if self.remaining < n:
            raise FTMSParseError("truncated", f"field '{field}' needs {n} byte(s) at offset {self.offset}, "
                                              f"only {self.remaining} available")
        chunk = self.data[self.offset:self.offset + n]
        self.offset += n
        return chunk

    def u8(self, f): return self._take(1, f)[0]
    def u16(self, f): return struct.unpack("<H", self._take(2, f))[0]
    def s16(self, f): return struct.unpack("<h", self._take(2, f))[0]
    def u32(self, f): return struct.unpack("<I", self._take(4, f))[0]

    def u24(self, f):
        b = self._take(3, f)
        return b[0] | (b[1] << 8) | (b[2] << 16)


# (flag bit, group name, group size in bytes). Group names are shared with the
# Swift and Monkey C decoders and reported in "truncated".
_GROUPS = [
    (0, "instantaneousSpeed", 2), (1, "averageSpeed", 2), (2, "totalDistance", 3), (3, "inclination", 4),
    (4, "elevationGain", 4), (5, "instantaneousPace", 1), (6, "averagePace", 1), (7, "expendedEnergy", 5),
    (8, "heartRate", 1), (9, "metabolicEquivalent", 1), (10, "elapsedTime", 2), (11, "remainingTime", 2),
    (12, "forceAndPower", 4),
]


def _decode_group(name: str, r: "_Reader", out: dict) -> None:
    if name == "instantaneousSpeed":
        out["instantaneousSpeedKmh"] = r.u16(name) / 100
    elif name == "averageSpeed":
        out["averageSpeedKmh"] = r.u16(name) / 100
    elif name == "totalDistance":
        out["totalDistanceMeters"] = r.u24(name)
    elif name == "inclination":
        incline, ramp = r.s16("inclination"), r.s16("rampAngleSetting")
        out["inclinationPercent"] = None if incline == 0x7FFF else incline / 10
        out["rampAngleDegrees"] = None if ramp == 0x7FFF else ramp / 10
    elif name == "elevationGain":
        out["positiveElevationGainMeters"] = r.u16("positiveElevationGain") / 10
        out["negativeElevationGainMeters"] = r.u16("negativeElevationGain") / 10
    elif name == "instantaneousPace":
        out["instantaneousPaceKmPerMin"] = r.u8(name) / 10
    elif name == "averagePace":
        out["averagePaceKmPerMin"] = r.u8(name) / 10
    elif name == "expendedEnergy":
        total, per_hour, per_min = r.u16("totalEnergy"), r.u16("energyPerHour"), r.u8("energyPerMinute")
        out["totalEnergyKcal"] = None if total == 0xFFFF else total
        out["energyPerHourKcal"] = None if per_hour == 0xFFFF else per_hour
        out["energyPerMinuteKcal"] = None if per_min == 0xFF else per_min
    elif name == "heartRate":
        out["heartRateBpm"] = r.u8(name)
    elif name == "metabolicEquivalent":
        out["metabolicEquivalent"] = r.u8(name) / 10
    elif name == "elapsedTime":
        out["elapsedTimeSeconds"] = r.u16(name)
    elif name == "remainingTime":
        out["remainingTimeSeconds"] = r.u16(name)
    elif name == "forceAndPower":
        force, power = r.s16("forceOnBelt"), r.s16("powerOutput")   # 0x7FFF = not available
        out["forceOnBeltNewtons"] = None if force == 0x7FFF else force
        out["powerOutputWatts"] = None if power == 0x7FFF else power


def parse_treadmill_data(data: bytes) -> dict:
    """Decode one Treadmill Data (0x2ACD) notification. Absent fields are None.

    Complete leading field groups are always decoded. If the packet ends inside
    a flagged group, decoding stops and out["truncated"] names that group (it is
    None for complete packets). Raises FTMSParseError only when the flags
    themselves are missing.
    """
    if len(data) == 0:
        raise FTMSParseError("empty", "empty characteristic value")
    r = _Reader(data)
    flags = r.u16("flags")
    out: dict = {name: None for name in TREADMILL_FIELDS}
    out["flags"] = flags
    out["truncated"] = None

    for bit, name, size in _GROUPS:
        present = not flags & 1 if bit == 0 else bool(flags & (1 << bit))   # bit 0 is inverted
        if not present:
            continue
        if r.remaining < size:
            out["truncated"] = name
            break
        _decode_group(name, r, out)

    out["unknownFlags"] = flags & ~KNOWN_FLAGS_MASK & 0xFFFF
    out["trailingByteCount"] = r.remaining
    out["moreData"] = bool(flags & 1)
    return out


MACHINE_FEATURES = ["Average Speed", "Cadence", "Total Distance", "Inclination", "Elevation Gain", "Pace",
                    "Step Count", "Resistance Level", "Stride Count", "Expended Energy", "Heart Rate Measurement",
                    "Metabolic Equivalent", "Elapsed Time", "Remaining Time", "Power Measurement",
                    "Force on Belt and Power Output", "User Data Retention"]
TARGET_SETTINGS = ["Speed Target", "Inclination Target", "Resistance Target", "Power Target", "Heart Rate Target",
                   "Targeted Expended Energy", "Targeted Step Number", "Targeted Stride Number", "Targeted Distance",
                   "Targeted Training Time", "Targeted Time in Two HR Zones", "Targeted Time in Three HR Zones",
                   "Targeted Time in Five HR Zones", "Indoor Bike Simulation", "Wheel Circumference",
                   "Spin Down Control", "Targeted Cadence"]


def parse_features(data: bytes) -> dict:
    if not data:
        raise FTMSParseError("empty", "empty characteristic value")
    r = _Reader(data)
    machine, target = r.u32("fitnessMachineFeatures"), r.u32("targetSettingFeatures")
    return {
        "machineFeatures": machine,
        "targetSettingFeatures": target,
        "supported": [n for i, n in enumerate(MACHINE_FEATURES) if machine & (1 << i)],
        "targets": [n for i, n in enumerate(TARGET_SETTINGS) if target & (1 << i)],
        "supportsTotalDistance": bool(machine & (1 << 2)),
        "supportsInclination": bool(machine & (1 << 3)),
        "supportsElapsedTime": bool(machine & (1 << 12)),
    }


def parse_speed_range(data: bytes) -> dict:
    r = _Reader(data)
    return {"minimum": r.u16("min") / 100, "maximum": r.u16("max") / 100, "increment": r.u16("inc") / 100}


def parse_inclination_range(data: bytes) -> dict:
    r = _Reader(data)
    return {"minimum": r.s16("min") / 10, "maximum": r.s16("max") / 10, "increment": r.u16("inc") / 10}


def parse_status(data: bytes) -> str:
    if not data:
        raise FTMSParseError("empty", "empty characteristic value")
    r = _Reader(data)
    op = r.u8("opCode")
    if op == 0x01:
        return "reset"
    if op == 0x02:
        return "pausedByUser" if r.u8("control") == 0x02 else "stoppedByUser"
    if op == 0x03:
        return "stoppedBySafetyKey"
    if op == 0x04:
        return "startedOrResumedByUser"
    if op == 0x05:
        return f"targetSpeedChanged:{r.u16('speed') / 100}"
    if op == 0x06:
        return f"targetInclineChanged:{r.s16('incline') / 10}"
    if op == 0xFF:
        return "controlPermissionLost"
    return f"other:0x{op:02X}:{data[1:].hex().upper()}"


def parse_advertisement_service_data(data: bytes) -> dict:
    r = _Reader(data)
    flags, machine_type = r.u8("flags"), r.u16("fitnessMachineType")
    names = ["Treadmill", "Cross Trainer", "Step Climber", "Stair Climber", "Rower", "Indoor Bike"]
    return {
        "fitnessMachineAvailable": bool(flags & 1),
        "isTreadmill": bool(machine_type & 1),
        "machineTypes": [n for i, n in enumerate(names) if machine_type & (1 << i)],
    }


def describe(uuid: str, data: bytes) -> str | None:
    """One-line description for known characteristics (None if unknown)."""
    u = normalize_uuid(uuid)
    try:
        if u == "2ACD":
            p = parse_treadmill_data(data)
            parts = [f"flags=0x{p['flags']:04X}"]
            for key, label, unit in [("instantaneousSpeedKmh", "speed", "km/h"), ("averageSpeedKmh", "avgSpeed", "km/h"),
                                     ("totalDistanceMeters", "distance", "m"), ("inclinationPercent", "incline", "%"),
                                     ("rampAngleDegrees", "ramp", "deg"), ("positiveElevationGainMeters", "elev+", "m"),
                                     ("elapsedTimeSeconds", "elapsed", "s"), ("remainingTimeSeconds", "remaining", "s"),
                                     ("heartRateBpm", "hr", ""), ("totalEnergyKcal", "kcal", "")]:
                if p[key] is not None:
                    parts.append(f"{label}={p[key]}{unit}")
            if p["moreData"]:
                parts.append("moreData")
            if p["unknownFlags"]:
                parts.append(f"unknownFlags=0x{p['unknownFlags']:04X}")
            if p["trailingByteCount"]:
                parts.append(f"trailingBytes={p['trailingByteCount']}")
            if p["truncated"]:
                parts.append(f"TRUNCATED at {p['truncated']} ({len(data)} bytes)")
            return " ".join(parts)
        if u == "2ACC":
            f = parse_features(data)
            return f"features: {', '.join(f['supported'])}; targets: {', '.join(f['targets'])}"
        if u == "2AD4":
            s = parse_speed_range(data)
            return f"speed {s['minimum']}-{s['maximum']} km/h step {s['increment']}"
        if u == "2AD5":
            s = parse_inclination_range(data)
            return f"incline {s['minimum']}-{s['maximum']} % step {s['increment']}"
        if u == "2ADA":
            return parse_status(data)
        if u in ("2A00", "2A24", "2A25", "2A26", "2A27", "2A28", "2A29"):
            return '"' + data.decode("utf-8", errors="replace") + '"'
    except FTMSParseError as e:
        return f"DECODE ERROR: {e}"
    return None


# --- Encoding (mock treadmill / tests only; the apps never write to a treadmill) ---

def encode_treadmill_data(fields: dict) -> bytes:
    """Inverse of parse_treadmill_data for the fields that are not None."""
    g = fields.get
    flags = 0
    if g("instantaneousSpeedKmh") is None:
        flags |= 1 << 0
    if g("averageSpeedKmh") is not None: flags |= 1 << 1
    if g("totalDistanceMeters") is not None: flags |= 1 << 2
    if g("inclinationPercent") is not None or g("rampAngleDegrees") is not None: flags |= 1 << 3
    if g("positiveElevationGainMeters") is not None or g("negativeElevationGainMeters") is not None: flags |= 1 << 4
    if g("elapsedTimeSeconds") is not None: flags |= 1 << 10
    if g("remainingTimeSeconds") is not None: flags |= 1 << 11
    if g("heartRateBpm") is not None: flags |= 1 << 8

    out = bytearray(struct.pack("<H", flags))
    if g("instantaneousSpeedKmh") is not None:
        out += struct.pack("<H", round(g("instantaneousSpeedKmh") * 100))
    if g("averageSpeedKmh") is not None:
        out += struct.pack("<H", round(g("averageSpeedKmh") * 100))
    if g("totalDistanceMeters") is not None:
        out += int(g("totalDistanceMeters")).to_bytes(3, "little")
    if flags & (1 << 3):
        incl, ramp = g("inclinationPercent"), g("rampAngleDegrees")
        out += struct.pack("<hh", 0x7FFF if incl is None else round(incl * 10),
                           0x7FFF if ramp is None else round(ramp * 10))
    if flags & (1 << 4):
        out += struct.pack("<HH", round((g("positiveElevationGainMeters") or 0) * 10),
                           round((g("negativeElevationGainMeters") or 0) * 10))
    if g("heartRateBpm") is not None:
        out += struct.pack("<B", g("heartRateBpm"))
    if g("elapsedTimeSeconds") is not None:
        out += struct.pack("<H", g("elapsedTimeSeconds"))
    if g("remainingTimeSeconds") is not None:
        out += struct.pack("<H", g("remainingTimeSeconds"))
    return bytes(out)


def fragment_treadmill_data(fields: dict, max_len: int = 20) -> list[bytes]:
    """Split into <= max_len notifications; only the final one carries speed (More Data = 0)."""
    whole = encode_treadmill_data(fields)
    if len(whole) <= max_len:
        return [whole]
    groups = [["averageSpeedKmh"], ["totalDistanceMeters"], ["inclinationPercent", "rampAngleDegrees"],
              ["positiveElevationGainMeters", "negativeElevationGainMeters"], ["heartRateBpm"],
              ["elapsedTimeSeconds"], ["remainingTimeSeconds"]]
    groups = [grp for grp in groups if any(fields.get(k) is not None for k in grp)]
    fragments: list[dict] = []
    current = {"instantaneousSpeedKmh": fields.get("instantaneousSpeedKmh")}
    for grp in reversed(groups):
        candidate = dict(current, **{k: fields.get(k) for k in grp})
        if len(encode_treadmill_data(candidate)) <= max_len:
            current = candidate
        else:
            fragments.insert(0, current)
            current = {k: fields.get(k) for k in grp}
    fragments.insert(0, current)
    return [encode_treadmill_data(f) for f in fragments]
