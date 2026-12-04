import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class RiftApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        var view = new RiftView();
        return [view, new RiftDelegate(view)];
    }
}
