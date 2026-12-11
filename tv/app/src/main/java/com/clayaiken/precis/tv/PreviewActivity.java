package com.clayaiken.precis.tv;

import android.app.Activity;
import android.os.Bundle;
import android.view.WindowManager;

/** The page on its own: what the screensaver will show. Back closes it. */
public final class PreviewActivity extends Activity {
    private Page page;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        page = new Page(this);
        setContentView(page.view());
    }

    @Override
    protected void onResume() {
        super.onResume();
        page.start();
    }

    @Override
    protected void onPause() {
        page.stop();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        page.destroy();
        super.onDestroy();
    }
}
