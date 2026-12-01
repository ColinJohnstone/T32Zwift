import Toybox.Lang;

// SIMULATED treadmill for development without hardware (and in the Connect IQ
// simulator, which has no BLE without extra hardware). Produces real FTMS
// Treadmill Data packets that go through FtmsDecoder exactly like live data.
// The UI labels this mode "DEMO DATA". Profile mirrors
// WorkoutProfile.thirtyMinuteIntervals in the Mac app.
class DemoSource {
    // [seconds, speed in 0.01 km/h, incline in 0.1 %]
    hidden var _segments = [
        [300, 800, 10], [240, 1150, 10], [120, 900, 10], [240, 1200, 10], [120, 900, 10],
        [240, 1250, 10], [120, 900, 0], [240, 1000, 40], [180, 700, 0]
    ];
    hidden var _second = 0;
    hidden var _speed = 0;      // 0.01 km/h
    hidden var _incline = 0;    // 0.1 %
    hidden var _distanceMm = 0; // millimetres, to avoid float drift

    function initialize() {
    }

    // Next packet (one per second) or null when the 30-minute workout is over.
    function next() {
        var seg = segmentAt(_second);
        if (seg == null) {
            return null;
        }
        var prev = _speed;
        _speed = approach(_speed, seg[1], 80);
        _incline = approach(_incline, seg[2], 5);
        // (prev + now)/2 [0.01 km/h] for 1 s -> mm: x * 10 / 3.6 / 2
        _distanceMm += ((prev + _speed) * 10000) / 7200;
        _second++;

        // Flags 0x040C: speed, total distance, inclination + ramp, elapsed time.
        var b = new [13]b;
        b[0] = 0x0C;
        b[1] = 0x04;
        b[2] = _speed & 0xFF;
        b[3] = (_speed >> 8) & 0xFF;
        var meters = _distanceMm / 1000;
        b[4] = meters & 0xFF;
        b[5] = (meters >> 8) & 0xFF;
        b[6] = (meters >> 16) & 0xFF;
        var inc = _incline & 0xFFFF;
        b[7] = inc & 0xFF;
        b[8] = (inc >> 8) & 0xFF;
        b[9] = 0xFF;   // ramp angle 0x7FFF = not available
        b[10] = 0x7F;
        b[11] = _second & 0xFF;
        b[12] = (_second >> 8) & 0xFF;
        return b;
    }

    hidden function segmentAt(t as Number) {
        var start = 0;
        for (var i = 0; i < _segments.size(); i++) {
            if (t < start + _segments[i][0]) {
                return _segments[i];
            }
            start += _segments[i][0];
        }
        return null;
    }

    hidden function approach(current as Number, target as Number, rate as Number) as Number {
        if (target > current) {
            return current + rate > target ? target : current + rate;
        }
        return current - rate < target ? target : current - rate;
    }
}
