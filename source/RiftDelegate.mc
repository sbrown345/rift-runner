import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Routes buttons and touch to the game. All state lives in the view.
//!
//! A touch that lands on one of the view's two Selectables reports only
//! onSelectable and its drags. One that lands on the line between them, or any
//! touch outside a run, comes as onTap (about 0.1 s), drags then onRelease, or
//! onHold then onRelease (fenix 9 Pro, firmware 7.22), so each of those is a press.
class RiftDelegate extends WatchUi.BehaviorDelegate {

    var mView;
    var mEscAt = -10000;
    var mTapAt = -10000;
    var mHeld = false;      // a hold or a drag in a run has already used this touch

    function initialize(view) {
        BehaviorDelegate.initialize();
        mView = view;
    }

    function onKeyPressed(evt) {
        var key = evt.getKey();
        if (key == WatchUi.KEY_UP) {
            mView.keySteer(-1);
        } else if (key == WatchUi.KEY_DOWN) {
            mView.keySteer(1);
        } else if (key == WatchUi.KEY_ENTER) {
            mView.action();
        } else if (key == WatchUi.KEY_ESC) {
            mEscAt = System.getTimer();
            return false;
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
        mTapAt = System.getTimer();
        mView.press(xy[0], xy[1]);
        return true;
    }

    function onHold(evt) {
        var xy = evt.getCoordinates();
        mHeld = true;
        if (!mView.finger(mView.sideOf(xy[0]))) { mView.press(xy[0], xy[1]); }
        return true;
    }

    function onRelease(evt) {
        if (mHeld) {
            mHeld = false;
            mView.lift();
        } else if (System.getTimer() - mTapAt > 300) {
            var xy = evt.getCoordinates();
            mView.press(xy[0], xy[1]);
        }
        return true;
    }

    //! A finger that slides onto the other half lights no Selectable, so the
    //! drags say which half it is on.
    function onDrag(evt as WatchUi.DragEvent) as Boolean {
        if (evt.getType() != WatchUi.DRAG_TYPE_STOP && mView.finger(mView.sideOf(evt.getCoordinates()[0]))) {
            mHeld = true;
        }
        return true;
    }

    function onSelectable(evt) {
        var zone = evt.getInstance();
        var state = zone.getState();
        if (state == :stateHighlighted) {
            mView.finger(zone.identifier);
        } else if (state == :stateDefault) {
            mHeld = false;
            mView.lift();
        }
        return true;
    }
}
