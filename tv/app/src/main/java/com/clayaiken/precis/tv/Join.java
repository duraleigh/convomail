package com.clayaiken.precis.tv;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.webkit.CookieManager;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;

import javax.net.ssl.HttpsURLConnection;

/**
 * This TV's place with the Précis helper: the key the helper gave it when
 * it joined, kept in the app's own private storage and nowhere else.
 */
final class Join {
    static final String HOST = "precis.clayaiken.com";
    static final String BASE = "https://" + HOST;
    static final String COOKIE = "precis_tv";

    private static final String PREFS = "precis";
    private static final String KEY = "key";

    private Join() {
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    static String key(Context context) {
        return prefs(context).getString(KEY, "");
    }

    static boolean joined(Context context) {
        return !key(context).isEmpty();
    }

    /** Forgets the key, here and in the page's own cookie. */
    static void leave(Context context) {
        prefs(context).edit().remove(KEY).apply();
        CookieManager cookies = CookieManager.getInstance();
        cookies.setCookie(BASE, COOKIE + "=; Path=/tv; Max-Age=0; Secure; HttpOnly; SameSite=Strict");
        cookies.flush();
    }

    /**
     * Trades a joining code from the helper's page for this TV's key.
     * Returns null when the TV is joined, else the reason in plain words.
     * Not to be called on the main thread.
     */
    static String join(Context context, String code) {
        HttpsURLConnection call = null;
        try {
            JSONObject ask = new JSONObject();
            ask.put("code", code.trim());
            ask.put("name", Build.MODEL == null || Build.MODEL.isEmpty() ? "TV" : Build.MODEL);
            ask.put("kind", "tv");
            byte[] body = ask.toString().getBytes(StandardCharsets.UTF_8);
            call = (HttpsURLConnection) new URL(BASE + "/api/pair").openConnection();
            call.setRequestMethod("POST");
            call.setConnectTimeout(15000);
            call.setReadTimeout(15000);
            call.setDoOutput(true);
            call.setRequestProperty("Content-Type", "application/json");
            try (OutputStream out = call.getOutputStream()) {
                out.write(body);
            }
            int status = call.getResponseCode();
            String text = read(status < 400 ? call.getInputStream() : call.getErrorStream());
            JSONObject answer = text.isEmpty() ? new JSONObject() : new JSONObject(text);
            String key = answer.optString("token", "");
            if (status == 200 && !key.isEmpty()) {
                prefs(context).edit().putString(KEY, key).apply();
                return null;
            }
            String why = answer.optString("error", "");
            return why.isEmpty() ? "The helper said no (" + status + ")." : why;
        } catch (Exception e) {
            return "This TV could not reach the Précis helper. Check its internet and try again.";
        } finally {
            if (call != null) {
                call.disconnect();
            }
        }
    }

    private static String read(InputStream in) throws java.io.IOException {
        if (in == null) {
            return "";
        }
        try (InputStream from = in; ByteArrayOutputStream to = new ByteArrayOutputStream()) {
            byte[] some = new byte[4096];
            int n;
            while ((n = from.read(some)) > 0 && to.size() < 65536) {
                to.write(some, 0, n);
            }
            return new String(to.toByteArray(), StandardCharsets.UTF_8);
        }
    }
}
