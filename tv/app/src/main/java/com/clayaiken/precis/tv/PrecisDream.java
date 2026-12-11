package com.clayaiken.precis.tv;

import android.service.dreams.DreamService;

/** The screensaver: the Précis page for as long as the TV is idle. */
public final class PrecisDream extends DreamService {
    private Page page;

    @Override
    public void onAttachedToWindow() {
        super.onAttachedToWindow();
        // Any press of the remote ends it, as with every screensaver.
        setInteractive(false);
        setFullscreen(true);
        setScreenBright(true);
        page = new Page(this);
        setContentView(page.view());
    }

    @Override
    public void onDreamingStarted() {
        super.onDreamingStarted();
        if (page != null) {
            page.start();
        }
    }

    @Override
    public void onDreamingStopped() {
        if (page != null) {
            page.stop();
        }
        super.onDreamingStopped();
    }

    @Override
    public void onDetachedFromWindow() {
        if (page != null) {
            page.destroy();
            page = null;
        }
        super.onDetachedFromWindow();
    }
}
