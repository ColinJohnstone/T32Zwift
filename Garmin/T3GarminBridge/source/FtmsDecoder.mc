import Toybox.Lang;

// Treadmill Data (0x2ACD) decoder - Fitness Machine Service 1.0, section 4.9.
//
// Mirrors macOS/T3GarminBridge/FTMS/TreadmillDataParser.swift and
// Tools/PacketDecoder/ftms.py. All three are checked against
// Shared/TestFixtures/ftms_fixtures.json (see tests/FixtureVectors.mc).
//
// Flags (uint16, little-endian) select the fields that follow, in bit order.
// Bit 0 is INVERTED: Instantaneous Speed is present when bit 0 == 0.
//
// Truncation: the Life Fitness T3 sends 31-byte records in ONE notification.
// If the watch's link only carries 20 bytes, the record may arrive cut short.
// Complete leading field groups are still valid (fixed field order), so they
// are returned and "truncated" names the first group that did not fit.
module FtmsDecoder {

    const FLAG_MORE_DATA = 0x0001;
    const FLAG_AVERAGE_SPEED = 0x0002;
    const FLAG_TOTAL_DISTANCE = 0x0004;
    const FLAG_INCLINATION = 0x0008;
    const FLAG_ELEVATION_GAIN = 0x0010;
    const FLAG_INSTANT_PACE = 0x0020;
    const FLAG_AVERAGE_PACE = 0x0040;
    const FLAG_EXPENDED_ENERGY = 0x0080;
    const FLAG_HEART_RATE = 0x0100;
    const FLAG_METABOLIC_EQUIVALENT = 0x0200;
    const FLAG_ELAPSED_TIME = 0x0400;
    const FLAG_REMAINING_TIME = 0x0800;
    const FLAG_FORCE_AND_POWER = 0x1000;
    const KNOWN_FLAGS_MASK = 0x1FFF;

    // Returns a Dictionary keyed by the same field names as the Swift/Python
    // decoders (absent fields are not present), or null when even the flags
    // are incomplete. A cut-short packet returns its complete leading groups
    // plus "truncated" => <group name>.
    function parseTreadmillData(b as ByteArray) as Dictionary or Null {
        var n = b.size();
        if (n < 2) {
            return null;
        }
        var flags = u16(b, 0);
        var i = 2;
        var out = {"flags" => flags};

        if ((flags & FLAG_MORE_DATA) == 0) {
            if (i + 2 > n) { return finish(out, flags, n, i, "instantaneousSpeed"); }
            out["instantaneousSpeedKmh"] = u16(b, i) / 100.0;
            i += 2;
        }
        if ((flags & FLAG_AVERAGE_SPEED) != 0) {
            if (i + 2 > n) { return finish(out, flags, n, i, "averageSpeed"); }
            out["averageSpeedKmh"] = u16(b, i) / 100.0;
            i += 2;
        }
        if ((flags & FLAG_TOTAL_DISTANCE) != 0) {
            if (i + 3 > n) { return finish(out, flags, n, i, "totalDistance"); }
            out["totalDistanceMeters"] = b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);
            i += 3;
        }
        if ((flags & FLAG_INCLINATION) != 0) {
            if (i + 4 > n) { return finish(out, flags, n, i, "inclination"); }
            var incline = s16(b, i);
            var ramp = s16(b, i + 2);
            if (incline != 0x7FFF) { out["inclinationPercent"] = incline / 10.0; }
            if (ramp != 0x7FFF) { out["rampAngleDegrees"] = ramp / 10.0; }
            i += 4;
        }
        if ((flags & FLAG_ELEVATION_GAIN) != 0) {
            if (i + 4 > n) { return finish(out, flags, n, i, "elevationGain"); }
            out["positiveElevationGainMeters"] = u16(b, i) / 10.0;
            out["negativeElevationGainMeters"] = u16(b, i + 2) / 10.0;
            i += 4;
        }
        if ((flags & FLAG_INSTANT_PACE) != 0) {
            if (i + 1 > n) { return finish(out, flags, n, i, "instantaneousPace"); }
            out["instantaneousPaceKmPerMin"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_AVERAGE_PACE) != 0) {
            if (i + 1 > n) { return finish(out, flags, n, i, "averagePace"); }
            out["averagePaceKmPerMin"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_EXPENDED_ENERGY) != 0) {
            if (i + 5 > n) { return finish(out, flags, n, i, "expendedEnergy"); }
            var total = u16(b, i);
            var perHour = u16(b, i + 2);
            var perMinute = b[i + 4];
            if (total != 0xFFFF) { out["totalEnergyKcal"] = total; }
            if (perHour != 0xFFFF) { out["energyPerHourKcal"] = perHour; }
            if (perMinute != 0xFF) { out["energyPerMinuteKcal"] = perMinute; }
            i += 5;
        }
        if ((flags & FLAG_HEART_RATE) != 0) {
            if (i + 1 > n) { return finish(out, flags, n, i, "heartRate"); }
            out["heartRateBpm"] = b[i];
            i += 1;
        }
        if ((flags & FLAG_METABOLIC_EQUIVALENT) != 0) {
            if (i + 1 > n) { return finish(out, flags, n, i, "metabolicEquivalent"); }
            out["metabolicEquivalent"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_ELAPSED_TIME) != 0) {
            if (i + 2 > n) { return finish(out, flags, n, i, "elapsedTime"); }
            out["elapsedTimeSeconds"] = u16(b, i);
            i += 2;
        }
        if ((flags & FLAG_REMAINING_TIME) != 0) {
            if (i + 2 > n) { return finish(out, flags, n, i, "remainingTime"); }
            out["remainingTimeSeconds"] = u16(b, i);
            i += 2;
        }
        if ((flags & FLAG_FORCE_AND_POWER) != 0) {
            if (i + 4 > n) { return finish(out, flags, n, i, "forceAndPower"); }
            var force = s16(b, i);
            var power = s16(b, i + 2);
            // 0x7FFF = not available (the T3 sends it for Force on Belt).
            if (force != 0x7FFF) { out["forceOnBeltNewtons"] = force; }
            if (power != 0x7FFF) { out["powerOutputWatts"] = power; }
            i += 4;
        }
        return finish(out, flags, n, i, null);
    }

    function finish(out as Dictionary, flags as Number, n as Number, i as Number, truncatedGroup) as Dictionary {
        out["unknownFlags"] = flags & ~KNOWN_FLAGS_MASK & 0xFFFF;
        out["trailingByteCount"] = n - i;
        if (truncatedGroup != null) {
            out["truncated"] = truncatedGroup;
        }
        return out;
    }

    // True when at least one data field (not just bookkeeping keys) was decoded.
    function hasDataField(p as Dictionary) as Boolean {
        var keys = p.keys();
        for (var k = 0; k < keys.size(); k++) {
            var key = keys[k];
            if (!(key.equals("flags") || key.equals("unknownFlags")
                    || key.equals("trailingByteCount") || key.equals("truncated"))) {
                return true;
            }
        }
        return false;
    }

    function u16(b as ByteArray, i as Number) as Number {
        return b[i] | (b[i + 1] << 8);
    }

    function s16(b as ByteArray, i as Number) as Number {
        var v = u16(b, i);
        return v >= 0x8000 ? v - 0x10000 : v;
    }

    // Uppercase hex for diagnostics.
    function toHex(b as ByteArray) as String {
        var digits = "0123456789ABCDEF";
        var s = "";
        for (var i = 0; i < b.size(); i++) {
            s += digits.substring(b[i] >> 4, (b[i] >> 4) + 1) + digits.substring(b[i] & 0x0F, (b[i] & 0x0F) + 1);
        }
        return s;
    }
}

// Parses raw BLE advertising data (sequence of [length][AD type][data] structures).
// Needed because the Life Fitness T3 does NOT list the FTMS service UUID in its
// advertisement; it sends FTMS Service Data (01 01 00 = available treadmill)
// in a separate advertising packet, plus the name "Treadmill" and manufacturer
// data with company ID 0x0330.
module AdvertParser {
    const AD_UUID16_INCOMPLETE = 0x02;
    const AD_UUID16_COMPLETE = 0x03;
    const AD_SERVICE_DATA_16 = 0x16;
    const AD_MANUFACTURER = 0xFF;

    // -1 = no FTMS information, 0 = FTMS but not a treadmill,
    //  1 = FTMS service data says treadmill, 2 = FTMS UUID listed (type unknown).
    function ftmsMachine(raw as ByteArray) as Number {
        var result = -1;
        var n = raw.size();
        var i = 0;
        while (i + 1 < n) {
            var len = raw[i];
            if (len == 0) {
                break;
            }
            var type = raw[i + 1];
            var start = i + 2;
            var end = i + 1 + len; // exclusive
            if (end > n) {
                break;
            }
            if (type == AD_SERVICE_DATA_16 && end - start >= 2 && raw[start] == 0x26 && raw[start + 1] == 0x18) {
                if (end - start >= 5) {
                    var machineType = raw[start + 3] | (raw[start + 4] << 8);
                    return (machineType & 0x0001) != 0 ? 1 : 0;
                }
                result = 2;
            } else if (type == AD_UUID16_INCOMPLETE || type == AD_UUID16_COMPLETE) {
                for (var j = start; j + 1 < end; j += 2) {
                    if (raw[j] == 0x26 && raw[j + 1] == 0x18 && result < 0) {
                        result = 2;
                    }
                }
            }
            i = end;
        }
        return result;
    }

    // Company identifier of the first manufacturer-specific data field, or null.
    function companyId(raw as ByteArray) {
        var n = raw.size();
        var i = 0;
        while (i + 1 < n) {
            var len = raw[i];
            if (len == 0) {
                break;
            }
            var end = i + 1 + len;
            if (end > n) {
                break;
            }
            if (raw[i + 1] == AD_MANUFACTURER && len >= 3) {
                return raw[i + 2] | (raw[i + 3] << 8);
            }
            i = end;
        }
        return null;
    }
}
