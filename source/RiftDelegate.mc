import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Routes buttons and touch to the game. All state lives in the view.
class RiftDelegate extends WatchUi.BehaviorDelegate {

    var mView;
    var mEscAt = -10000;

    function initialize(view) {
        BehaviorDelegate.initialize();
        mView = view;
    }

    function onKeyPressed(evt) {
        var key = evt.getKey();
        if (key == WatchUi.KEY_UP) {
            mView.keySteer(-1, true);
        } else if (key == WatchUi.KEY_DOWN) {
            mView.keySteer(1, true);
        } else if (key == WatchUi.KEY_ENTER) {
            mView.action(true);
        } else if (key == WatchUi.KEY_ESC) {
            mEscAt = System.getTimer();
            return false;
        } else {
            return false;
        }
        return true;
    }

    function onKeyReleased(evt) {
        var key = evt.getKey();
        if (key == WatchUi.KEY_UP) {
            mView.keySteer(-1, false);
        } else if (key == WatchUi.KEY_DOWN) {
            mView.keySteer(1, false);
        } else if (key == WatchUi.KEY_ENTER) {
            mView.action(false);
        } else {
            return false;
        }
        return true;
    }

    // A right swipe also raises onBack; only a real BACK press may leave a run.
    function onBack() {
        var fromKey = (System.getTimer() - mEscAt) < 800;
        return mView.back(fromKey);
    }

    function onMenu() {
        mView.openMenu();
        return true;
    }

    function onNextPage() {
        return true;
    }

    function onPreviousPage() {
        return true;
    }

    function onTap(evt) {
        var xy = evt.getCoordinates();
        mView.tap(xy[0], xy[1]);
        return true;
    }

    function onDrag(evt as WatchUi.DragEvent) as Boolean {
        mView.drag(evt.getType(), evt.getCoordinates()[0]);
        return true;
    }
}
