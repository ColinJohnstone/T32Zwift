import Toybox.Lang;
import Toybox.WatchUi;

// START/SELECT toggles km <-> miles. MENU (long-press UP) opens the menu.
class MainDelegate extends WatchUi.BehaviorDelegate {
    hidden var _manager;
    hidden var _metrics;

    function initialize(manager, metrics) {
        BehaviorDelegate.initialize();
        _manager = manager;
        _metrics = metrics;
    }

    function onSelect() {
        UnitPrefs.setUseMiles(!UnitPrefs.useMiles());
        WatchUi.requestUpdate();
        return true;
    }

    function onMenu() {
        var menu = new WatchUi.Menu2({:title => "T3 Bridge"});
        menu.addItem(new WatchUi.MenuItem("Units", UnitPrefs.useMiles() ? "Miles" : "Kilometres", :units, {}));
        menu.addItem(new WatchUi.MenuItem("Diagnostics", null, :diagnostics, {}));
        menu.addItem(new WatchUi.MenuItem("Reconnect", "Scan for treadmill", :reconnect, {}));
        menu.addItem(new WatchUi.MenuItem(_manager.isDemo() ? "Stop demo" : "Demo data", "Simulated workout", :demo, {}));
        WatchUi.pushView(menu, new MainMenuDelegate(_manager, _metrics), WatchUi.SLIDE_UP);
        return true;
    }
}

class MainMenuDelegate extends WatchUi.Menu2InputDelegate {
    hidden var _manager;
    hidden var _metrics;

    function initialize(manager, metrics) {
        Menu2InputDelegate.initialize();
        _manager = manager;
        _metrics = metrics;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == :units) {
            UnitPrefs.setUseMiles(!UnitPrefs.useMiles());
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :diagnostics) {
            WatchUi.pushView(new DiagnosticsView(_manager, _metrics), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :reconnect) {
            _manager.restart();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :demo) {
            if (_manager.isDemo()) {
                _manager.restart();
            } else {
                _manager.startDemo();
            }
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }
}
