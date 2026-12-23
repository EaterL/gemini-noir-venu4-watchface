import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class GeminiNoirApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [ new GeminiNoirView() ];
    }
}

function getApp() as GeminiNoirApp {
    return Application.getApp() as GeminiNoirApp;
}
