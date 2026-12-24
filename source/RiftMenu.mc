import Toybox.Lang;
import Toybox.WatchUi;

//! The options menu. Toggle items carry their OPT_ bit as the id; the other
//! ids are the 2001.. numbers given in RiftView.buildMenu().
class RiftMenuDelegate extends WatchUi.Menu2InputDelegate {

    var mView;

    function initialize(view) {
        Menu2InputDelegate.initialize();
        mView = view;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == 2001) {
            item.setSubLabel(mView.cycleDist());
            WatchUi.requestUpdate();
        } else if (id == 2002) {
            mView.setTilt(item.isEnabled());
        } else if (id == 2003) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mView.startPerf();
        } else if (id == 2004) {
            if (mView.mRes != null) {
                WatchUi.popView(WatchUi.SLIDE_DOWN);
                mView.showResults();
            }
        } else if (id == 2005) {
            item.setSubLabel(mView.soundTest());
            WatchUi.requestUpdate();
        } else if (id == 2007) {
            item.setSubLabel(mView.cycleTilt());
            WatchUi.requestUpdate();
        } else if (id == 2006) {
            // only says why there are no sound files
        } else if (id == OPT_SOUND) {
            mView.setSound(item.isEnabled());
        } else {
            mView.setOpt(id, item.isEnabled());
            if (id == OPT_MUSIC && item.isEnabled()) {
                mView.setSound(true);
                mView.mSoundItem.setEnabled(true);
            }
        }
    }
}
