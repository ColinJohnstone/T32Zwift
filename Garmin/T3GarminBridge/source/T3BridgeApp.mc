import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Entry point (manifest entry="T3BridgeApp").
module AppInfo {
    const VERSION = "0.2.0";
}

class T3BridgeApp extends Application.AppBase {
    var metrics;
    var manager;
    hidden var _uiTimer;

    function initialize() {
        AppBase.initialize();
        metrics = new TreadmillMetrics();
        manager = new ConnectionManager(metrics);
        _uiTimer = new Timer.Timer();
    }

    function onStart(state) {
        manager.start();
        // 1 Hz: refresh staleness display and drive demo mode.
        _uiTimer.start(method(:onTick), 1000, true);
    }

    function onStop(state) {
        _uiTimer.stop();
        manager.stop();
    }

    function onTick() as Void {
        manager.tick(System.getTimer());
        WatchUi.requestUpdate();
    }

    function getInitialView() {
        return [new MainView(manager, metrics), new MainDelegate(manager, metrics)];
    }
}

module UnitPrefs {
    function useMiles() as Boolean {
        var v = Application.Storage.getValue("useMiles");
        return v != null && v == true;
    }

    function setUseMiles(v as Boolean) as Void {
        Application.Storage.setValue("useMiles", v);
    }
}
