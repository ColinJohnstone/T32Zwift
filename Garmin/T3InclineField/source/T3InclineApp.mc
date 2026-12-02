import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// Entry point (manifest entry="T3InclineApp").
class T3InclineApp extends Application.AppBase {
    hidden var _link;

    function initialize() {
        AppBase.initialize();
        _link = new InclineLink();
    }

    function onStart(state) {
        _link.start();
    }

    function onStop(state) {
        _link.stop();
    }

    function getInitialView() {
        return [new InclineField(_link)];
    }
}
