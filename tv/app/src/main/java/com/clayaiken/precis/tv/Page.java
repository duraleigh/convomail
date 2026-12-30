package com.clayaiken.precis.tv;

import android.content.Context;
import android.graphics.Color;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextClock;
import android.widget.TextView;

import java.io.ByteArrayInputStream;
import java.io.IOException;

/**
 * The helper's TV page, edge to edge, with nothing of a browser around it.
 *
 * It opens that one page and nothing else: any other address is refused.
 * When the page cannot be had (no internet, or the TV is not joined) it
 * shows the time and one plain sentence instead of an error page, and
 * tries again each minute.
 */
final class Page {
    private static final long AGAIN = 60_000;

    private final Context context;
    private final FrameLayout root;
    private final LinearLayout instead;
    private final TextView words;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable again = this::load;
    private WebView web;
    private boolean failed;
    private boolean running;

    Page(Context context) {
        this.context = context;
        // The background picked on the TV, also behind the clock when the page cannot be had.
        int page = 0xFF000000 | Look.rgb(context, Look.Part.PAGE);
        boolean black = Look.blackWriting(context);
        root = new FrameLayout(context);
        root.setBackgroundColor(page);

        instead = new LinearLayout(context);
        instead.setOrientation(LinearLayout.VERTICAL);
        instead.setGravity(Gravity.CENTER);
        instead.setBackgroundColor(page);
        TextClock clock = new TextClock(context);
        clock.setFormat12Hour("HH:mm");
        clock.setFormat24Hour("HH:mm");
        clock.setTextColor(black ? Color.BLACK : Color.WHITE);
        clock.setTextSize(TypedValue.COMPLEX_UNIT_SP, 96);
        clock.setGravity(Gravity.CENTER);
        instead.addView(clock, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        words = new TextView(context);
        words.setTextColor(black ? 0xFF404040 : 0xFFC8C8C8);
        words.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        words.setGravity(Gravity.CENTER);
        words.setLineSpacing(0, 1.25f);
        instead.addView(words, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        root.addView(instead, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        say("");
    }

    View view() {
        return root;
    }

    void start() {
        running = true;
        load();
    }

    void stop() {
        running = false;
        handler.removeCallbacks(again);
    }

    void destroy() {
        stop();
        drop();
    }

    private void drop() {
        if (web != null) {
            root.removeView(web);
            web.stopLoading();
            web.destroy();
            web = null;
        }
    }

    /** The time, and [text] under it, in place of the page. */
    private void say(String text) {
        words.setText(text);
        instead.setVisibility(View.VISIBLE);
        if (web != null) {
            web.setVisibility(View.INVISIBLE);
        }
    }

    private void fail(String text) {
        failed = true;
        say(text);
        handler.removeCallbacks(again);
        if (running) {
            handler.postDelayed(again, AGAIN);
        }
    }

    private static boolean mine(Uri address) {
        String path = address.getPath();
        return "https".equals(address.getScheme()) && Join.HOST.equals(address.getHost()) && path != null && (path.equals("/tv") || path.startsWith("/tv/"));
    }

    private void load() {
        handler.removeCallbacks(again);
        if (!Join.joined(context)) {
            fail("This TV is not joined to Précis yet.\nOpen Précis from the TV's apps to join it.");
            return;
        }
        if (web == null) {
            web = make();
            root.addView(web, 0, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        }
        failed = false;
        // The key goes to the helper as a cookie the page itself cannot read.
        CookieManager cookies = CookieManager.getInstance();
        cookies.setAcceptCookie(true);
        cookies.setCookie(Join.BASE, Join.COOKIE + "=" + Uri.encode(Join.key(context)) + "; Path=/tv; Max-Age=31536000; Secure; HttpOnly; SameSite=Strict");
        web.loadUrl(Join.BASE + "/tv");
    }

    private WebView make() {
        WebView view = new WebView(context);
        view.setBackgroundColor(0xFF000000 | Look.rgb(context, Look.Part.PAGE));
        view.setFocusable(false);
        view.setFocusableInTouchMode(false);
        view.setVerticalScrollBarEnabled(false);
        view.setHorizontalScrollBarEnabled(false);
        view.setOverScrollMode(View.OVER_SCROLL_NEVER);
        view.setVisibility(View.INVISIBLE);
        WebSettings settings = view.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setTextZoom(100);
        settings.setUseWideViewPort(true);
        settings.setLoadWithOverviewMode(true);
        settings.setSupportZoom(false);
        // The page asks for the colors picked on the TV, and for the sound
        // when a new email comes in. It is only ever the helper's TV page.
        view.addJavascriptInterface(new Bridge(), "PrecisTv");
        view.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
                // Only the TV page; a link to anywhere else goes nowhere.
                return !mine(request.getUrl());
            }

            @Override
            public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest request) {
                Uri address = request.getUrl();
                if (!mine(address)) {
                    return new WebResourceResponse("text/plain", "utf-8", 403, "Not allowed", null, new ByteArrayInputStream(new byte[0]));
                }
                // The page's typeface comes with the app, not over the internet.
                if ("/tv/font/GoogleSans.ttf".equals(address.getPath())) {
                    try {
                        return new WebResourceResponse("font/ttf", null, context.getAssets().open("GoogleSans.ttf"));
                    } catch (IOException e) {
                        return null;
                    }
                }
                return null;
            }

            @Override
            public void onReceivedError(WebView v, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) {
                    fail("Précis cannot reach its helper.\nIt will try again in a minute.");
                }
            }

            @Override
            public void onReceivedHttpError(WebView v, WebResourceRequest request, WebResourceResponse response) {
                if (request.isForMainFrame()) {
                    fail(response.getStatusCode() == 403
                            ? "This TV is no longer joined to Précis.\nOpen Précis from the TV's apps to join it again."
                            : "The Précis helper had a problem.\nIt will try again in a minute.");
                }
            }

            @Override
            public void onPageFinished(WebView v, String url) {
                if (!failed && web != null) {
                    web.setVisibility(View.VISIBLE);
                    instead.setVisibility(View.GONE);
                }
            }

            @Override
            public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail detail) {
                // The part of Android that draws pages stopped: start over with a new one.
                drop();
                fail("");
                return true;
            }
        });
        return view;
    }

    /** What the page may ask of the TV: its colors, and its sound for a new email. */
    private final class Bridge {
        @JavascriptInterface
        public String look() {
            return Look.css(context);
        }

        /** A new email came into Needs you or Good to know; [hour] is the owner's. Quiet outside 06:00–20:00. */
        @JavascriptInterface
        public void newMail(int hour) {
            if (hour >= 6 && hour < 20) {
                Sounds.play(Look.sound(context));
            }
        }
    }
}
