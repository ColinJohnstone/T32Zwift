import Toybox.Lang;

// Display state built from decoded Treadmill Data packets. Mirrors the rules of
// macOS/T3GarminBridge/Services/MetricsEngine.swift:
//  * latest value wins per field (FTMS may split a record over notifications)
//  * treadmill-reported distance is preferred; integration only if never reported
//  * pace is calculated from speed; incline only when the treadmill reports it
//  * values older than STALE_MS are stale and must not be shown as current
class TreadmillMetrics {
    const STALE_MS = 3000;
    const MAX_INTEGRATION_GAP_MS = 5000;
    const MIN_SPEED_FOR_PACE_KMH = 1.0;

    var speedKmh = null;            // Float or null
    var distanceM = null;           // Float or null
    var distanceIsCalculated = false;
    var inclinePct = null;          // Float or null
    var elapsedS = null;            // Number or null
    var elapsedIsCalculated = false;
    var lastUpdateMs = null;        // Number or null (System.getTimer)
    var packetsOk = 0;
    var packetsRejected = 0;
    var sessionResets = 0;
    var lastHex = "";
    var lastFlags = null;

    hidden var _reportedDistance = false;
    hidden var _lastReportedDistance = null;
    hidden var _reportedElapsed = false;
    hidden var _integratedM = 0.0;
    hidden var _lastSpeedMs = null;
    hidden var _lastSpeed = null;
    hidden var _movingSinceMs = null;

    function initialize() {
    }

    function reset() as Void {
        speedKmh = null;
        distanceM = null;
        distanceIsCalculated = false;
        inclinePct = null;
        elapsedS = null;
        elapsedIsCalculated = false;
        lastUpdateMs = null;
        lastHex = "";
        lastFlags = null;
        resetSession();
    }

    hidden function resetSession() as Void {
        _reportedDistance = false;
        _lastReportedDistance = null;
        _reportedElapsed = false;
        _integratedM = 0.0;
        _lastSpeedMs = null;
        _lastSpeed = null;
        _movingSinceMs = null;
        distanceM = null;
        elapsedS = null;
    }

    // Returns true if the packet decoded.
    function ingest(bytes as ByteArray, nowMs as Number) as Boolean {
        lastHex = FtmsDecoder.toHex(bytes);
        var p = FtmsDecoder.parseTreadmillData(bytes);
        if (p == null) {
            packetsRejected++;
            return false;
        }
        packetsOk++;
        lastFlags = p["flags"];

        if (p.hasKey("totalDistanceMeters") && _lastReportedDistance != null
                && _lastReportedDistance - p["totalDistanceMeters"] > 10) {
            resetSession();
            sessionResets++;
        }

        if (p.hasKey("instantaneousSpeedKmh")) {
            var s = p["instantaneousSpeedKmh"];
            if (s >= 0 && s <= 40) {
                applySpeed(s, nowMs);
            }
        }

        if (p.hasKey("totalDistanceMeters")) {
            _reportedDistance = true;
            _lastReportedDistance = p["totalDistanceMeters"];
            distanceM = p["totalDistanceMeters"].toFloat();
            distanceIsCalculated = false;
        }

        if (p.hasKey("inclinationPercent")) {
            var inc = p["inclinationPercent"];
            if (inc >= -15 && inc <= 40) {
                inclinePct = inc;
            }
        }

        if (p.hasKey("elapsedTimeSeconds")) {
            _reportedElapsed = true;
            elapsedS = p["elapsedTimeSeconds"];
            elapsedIsCalculated = false;
        } else if (!_reportedElapsed && _movingSinceMs != null) {
            elapsedS = (nowMs - _movingSinceMs) / 1000;
            elapsedIsCalculated = true;
        }

        lastUpdateMs = nowMs;
        return true;
    }

    hidden function applySpeed(s, nowMs as Number) as Void {
        speedKmh = s;
        if (s > 0 && _movingSinceMs == null) {
            _movingSinceMs = nowMs;
        }
        if (!_reportedDistance) {
            if (_lastSpeedMs != null) {
                var dt = nowMs - _lastSpeedMs;
                if (dt > 0 && dt <= MAX_INTEGRATION_GAP_MS) {
                    _integratedM += (_lastSpeed + s) / 2.0 / 3.6 * dt / 1000.0;
                }
            }
            distanceM = _integratedM;
            distanceIsCalculated = true;
        }
        _lastSpeedMs = nowMs;
        _lastSpeed = s;
    }

    function isStale(nowMs as Number) as Boolean {
        return lastUpdateMs == null || nowMs - lastUpdateMs > STALE_MS;
    }

    // Seconds per km, or null when stopped / unknown.
    function paceSecPerKm() {
        if (speedKmh == null || speedKmh < MIN_SPEED_FOR_PACE_KMH) {
            return null;
        }
        return 3600.0 / speedKmh;
    }
}

module Fmt {
    const KM_PER_MILE = 1.609344;

    // 330.0 -> "5:30"; null -> "--:--"
    function pace(seconds) as String {
        if (seconds == null || seconds <= 0 || seconds >= 6000) {
            return "--:--";
        }
        var total = (seconds + 0.5).toNumber();
        return (total / 60).format("%d") + ":" + (total % 60).format("%02d");
    }

    function duration(seconds) as String {
        if (seconds == null || seconds < 0) {
            return "--:--";
        }
        var h = seconds / 3600;
        var m = (seconds % 3600) / 60;
        var s = seconds % 60;
        if (h > 0) {
            return h.format("%d") + ":" + m.format("%02d") + ":" + s.format("%02d");
        }
        return m.format("%d") + ":" + s.format("%02d");
    }

    function decimal(value, places as Number) as String {
        if (value == null) {
            return "--";
        }
        return value.format("%." + places.format("%d") + "f");
    }
}
