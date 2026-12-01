import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Running dashboard. Pace is the hero metric. Instantaneous values (pace,
// speed) are replaced by "--" when data is stale; cumulative values
// (distance, incline, time) are greyed out. Status line is always visible.
class MainView extends WatchUi.View {
    hidden var _manager;
    hidden var _metrics;

    function initialize(manager, metrics) {
        View.initialize();
        _manager = manager;
        _metrics = metrics;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var now = System.getTimer();
        var stale = _metrics.isStale(now) || !_manager.isLive();
        var miles = UnitPrefs.useMiles();
        var center = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        // Status line
        dc.setColor(statusColor(stale), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.11, Graphics.FONT_XTINY, _manager.statusText(), center);

        var valueColor = stale ? Graphics.COLOR_DK_GRAY : Graphics.COLOR_WHITE;
        var labelColor = Graphics.COLOR_LT_GRAY;

        // PACE (hero)
        var pace = _metrics.paceSecPerKm();
        if (pace != null && miles) {
            pace = pace * Fmt.KM_PER_MILE;
        }
        var paceText = stale ? "--:--" : Fmt.pace(pace);
        dc.setColor(labelColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.21, Graphics.FONT_XTINY, miles ? "PACE /mi" : "PACE /km", center);
        var heroFont = Graphics.FONT_NUMBER_THAI_HOT;
        if (dc.getTextWidthInPixels("00:00", heroFont) > w * 0.78) {
            heroFont = Graphics.FONT_NUMBER_HOT;
        }
        dc.setColor(stale ? Graphics.COLOR_DK_GRAY : Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.36, heroFont, paceText, center);

        // SPEED | INCLINE
        var speed = _metrics.speedKmh;
        if (speed != null && miles) {
            speed = speed / Fmt.KM_PER_MILE;
        }
        var leftX = cx - w * 0.21;
        var rightX = cx + w * 0.21;
        dc.setColor(labelColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(leftX, h * 0.55, Graphics.FONT_XTINY, miles ? "SPEED mph" : "SPEED km/h", center);
        dc.drawText(rightX, h * 0.55, Graphics.FONT_XTINY, "INCLINE %", center);
        dc.setColor(valueColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(leftX, h * 0.64, Graphics.FONT_NUMBER_MILD, stale ? "--" : Fmt.decimal(speed, 1), center);
        dc.drawText(rightX, h * 0.64, Graphics.FONT_NUMBER_MILD, Fmt.decimal(_metrics.inclinePct, 1), center);

        // DISTANCE
        var dist = _metrics.distanceM;
        var distText = "--";
        if (dist != null) {
            distText = Fmt.decimal(miles ? dist / 1609.344 : dist / 1000.0, 2);
        }
        dc.setColor(labelColor, Graphics.COLOR_TRANSPARENT);
        var distLabel = miles ? "DISTANCE mi" : "DISTANCE km";
        if (_metrics.distanceIsCalculated && dist != null) {
            distLabel += " (calc)";
        }
        dc.drawText(cx, h * 0.76, Graphics.FONT_XTINY, distLabel, center);
        dc.setColor(valueColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.84, Graphics.FONT_NUMBER_MILD, distText, center);

        // ELAPSED
        dc.setColor(labelColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.93, Graphics.FONT_XTINY, Fmt.duration(_metrics.elapsedS), center);
    }

    hidden function statusColor(stale as Boolean) {
        if (_manager.isDemo()) {
            return Graphics.COLOR_PURPLE;
        }
        var s = _manager.state;
        if (s == STATE_STREAMING && !stale) {
            return Graphics.COLOR_GREEN;
        }
        if (s == STATE_FAILED || s == STATE_UNSUPPORTED || s == STATE_STALE) {
            return Graphics.COLOR_RED;
        }
        return Graphics.COLOR_YELLOW;
    }
}

// Diagnostics page (opened from the menu).
class DiagnosticsView extends WatchUi.View {
    hidden var _manager;
    hidden var _metrics;

    function initialize(manager, metrics) {
        View.initialize();
        _manager = manager;
        _metrics = metrics;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var distSource = "-";
        if (_metrics.distanceM != null) {
            distSource = _metrics.distanceIgnored ? "calc (T3 stuck)" : (_metrics.distanceIsCalculated ? "calc" : "treadmill");
        }
        var lines = [
            "T3 Bridge " + AppInfo.VERSION,
            "State: " + _manager.statusText(),
            _manager.detail,
            "Device: " + (_manager.deviceName != null ? _manager.deviceName : "-")
                + " " + (_manager.lastRssi != null ? _manager.lastRssi.toString() : ""),
            "Match: " + (_manager.matchReason.length() > 0 ? _manager.matchReason : "-"),
            "Seen: " + _manager.seenCount.toString() + " (cand " + _manager.ftmsSeenCount.toString() + ")",
            "Names: " + truncate(_manager.seenNames, 22),
            "Pkts ok/bad/cut: " + _metrics.packetsOk.toString() + "/" + _metrics.packetsRejected.toString()
                + "/" + _metrics.packetsTruncated.toString(),
            "Len: " + _metrics.lastLen.toString() + " Flags: " + (_metrics.lastFlags != null ? _metrics.lastFlags.format("0x%04X") : "-"),
            "Cut at: " + (_metrics.lastTruncated != null ? _metrics.lastTruncated : "-"),
            "Dist: " + distSource,
            "Event: " + truncate(_manager.lastEvent, 22)
        ];
        var lineH = dc.getFontHeight(Graphics.FONT_XTINY);
        var y = h * 0.10;
        for (var i = 0; i < lines.size(); i++) {
            dc.drawText(w / 2, y, Graphics.FONT_XTINY, lines[i], Graphics.TEXT_JUSTIFY_CENTER);
            y += lineH;
        }
    }

    hidden function truncate(s as String, n as Number) as String {
        return s.length() > n ? s.substring(0, n) + ".." : s;
    }
}
