import Toybox.Activity;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// The tile shown in Garmin's native Treadmill / Indoor Run data screen.
// Shows "2.5%" while live data arrives, otherwise a short connection status
// ("Search", "Link", "No data"...). Never shows an old incline as current.
class InclineField extends WatchUi.SimpleDataField {
    hidden var _link;
    hidden var _fitIncline;

    function initialize(link) {
        SimpleDataField.initialize();
        label = "Incline";
        _link = link;
        // Recorded once per second into the activity; charted in Garmin Connect
        // (see resources/fitcontributions). Only written while data is fresh.
        _fitIncline = createField("treadmill_incline", 0, FitContributor.DATA_TYPE_FLOAT,
                                  {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "%"});
    }

    // Called by the activity about once per second; also drives the BLE link
    // (data fields cannot use timers).
    function compute(info) {
        var now = System.getTimer();
        _link.tick(now);
        var incline = _link.freshIncline(now);
        if (incline != null) {
            _fitIncline.setData(incline.toFloat());
            return incline.format("%.1f") + "%";
        }
        return _link.shortStatus();
    }
}
