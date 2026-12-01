import Toybox.Lang;

// Treadmill Data (0x2ACD) decoder - Fitness Machine Service 1.0, section 4.9.
//
// Mirrors macOS/T3GarminBridge/FTMS/TreadmillDataParser.swift and
// Tools/PacketDecoder/ftms.py. All three are checked against
// Shared/TestFixtures/ftms_fixtures.json (see tests/FixtureVectors.mc).
//
// Flags (uint16, little-endian) select the fields that follow, in bit order.
// Bit 0 is INVERTED: Instantaneous Speed is present when bit 0 == 0.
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
    // decoders (absent fields are not present), or null when the packet is
    // empty or truncated. Truncated packets are rejected as a whole so that
    // partially decoded values are never displayed.
    function parseTreadmillData(b as ByteArray) as Dictionary or Null {
        var n = b.size();
        if (n < 2) {
            return null;
        }
        var flags = u16(b, 0);
        var i = 2;
        var out = {"flags" => flags};

        if ((flags & FLAG_MORE_DATA) == 0) {
            if (i + 2 > n) { return null; }
            out["instantaneousSpeedKmh"] = u16(b, i) / 100.0;
            i += 2;
        }
        if ((flags & FLAG_AVERAGE_SPEED) != 0) {
            if (i + 2 > n) { return null; }
            out["averageSpeedKmh"] = u16(b, i) / 100.0;
            i += 2;
        }
        if ((flags & FLAG_TOTAL_DISTANCE) != 0) {
            if (i + 3 > n) { return null; }
            out["totalDistanceMeters"] = b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);
            i += 3;
        }
        if ((flags & FLAG_INCLINATION) != 0) {
            if (i + 4 > n) { return null; }
            var incline = s16(b, i);
            var ramp = s16(b, i + 2);
            if (incline != 0x7FFF) { out["inclinationPercent"] = incline / 10.0; }
            if (ramp != 0x7FFF) { out["rampAngleDegrees"] = ramp / 10.0; }
            i += 4;
        }
        if ((flags & FLAG_ELEVATION_GAIN) != 0) {
            if (i + 4 > n) { return null; }
            out["positiveElevationGainMeters"] = u16(b, i) / 10.0;
            out["negativeElevationGainMeters"] = u16(b, i + 2) / 10.0;
            i += 4;
        }
        if ((flags & FLAG_INSTANT_PACE) != 0) {
            if (i + 1 > n) { return null; }
            out["instantaneousPaceKmPerMin"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_AVERAGE_PACE) != 0) {
            if (i + 1 > n) { return null; }
            out["averagePaceKmPerMin"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_EXPENDED_ENERGY) != 0) {
            if (i + 5 > n) { return null; }
            var total = u16(b, i);
            var perHour = u16(b, i + 2);
            var perMinute = b[i + 4];
            if (total != 0xFFFF) { out["totalEnergyKcal"] = total; }
            if (perHour != 0xFFFF) { out["energyPerHourKcal"] = perHour; }
            if (perMinute != 0xFF) { out["energyPerMinuteKcal"] = perMinute; }
            i += 5;
        }
        if ((flags & FLAG_HEART_RATE) != 0) {
            if (i + 1 > n) { return null; }
            out["heartRateBpm"] = b[i];
            i += 1;
        }
        if ((flags & FLAG_METABOLIC_EQUIVALENT) != 0) {
            if (i + 1 > n) { return null; }
            out["metabolicEquivalent"] = b[i] / 10.0;
            i += 1;
        }
        if ((flags & FLAG_ELAPSED_TIME) != 0) {
            if (i + 2 > n) { return null; }
            out["elapsedTimeSeconds"] = u16(b, i);
            i += 2;
        }
        if ((flags & FLAG_REMAINING_TIME) != 0) {
            if (i + 2 > n) { return null; }
            out["remainingTimeSeconds"] = u16(b, i);
            i += 2;
        }
        if ((flags & FLAG_FORCE_AND_POWER) != 0) {
            if (i + 4 > n) { return null; }
            out["forceOnBeltNewtons"] = s16(b, i);
            out["powerOutputWatts"] = s16(b, i + 2);
            i += 4;
        }
        out["unknownFlags"] = flags & ~KNOWN_FLAGS_MASK & 0xFFFF;
        out["trailingByteCount"] = n - i;
        return out;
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
