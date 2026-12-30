package com.clayaiken.precis.tv;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.Locale;

/**
 * The screensaver's colors and its sound, as picked on the TV with the
 * remote. Kept on the TV itself; the page asks for them each time it opens.
 *
 * Each of the four colors is one of twelve ready ones or a custom one made
 * from shade, strength and lightness. The Lede card and the email cards can
 * also be made see-through, in steps of 10%. The writing is white or black.
 */
final class Look {
    /** One of the four colors that can be changed. */
    enum Part {
        PAGE("Background", "page", 1),
        LEDE("The Lede card", "lede", 0),
        HEAD("Section headings", "head", 0),
        CARD("Email cards", "card", 0);

        final String words;
        final String key;
        /** Which ready color is the usual one. */
        final int usual;

        Part(String words, String key, int usual) {
            this.words = words;
            this.key = key;
            this.usual = usual;
        }
    }

    /** A ready color: its name and its value (0xRRGGBB). */
    static final class Swatch {
        final String name;
        final int rgb;

        Swatch(String name, int rgb) {
            this.name = name;
            this.rgb = rgb;
        }
    }

    private static final Swatch[] PAGE = {
        new Swatch("Pure black (OLED)", 0x000000),
        new Swatch("Usual dark gray", 0x1C1C1C),
        new Swatch("Charcoal", 0x121212),
        new Swatch("Midnight blue", 0x0D1B2A),
        new Swatch("Deep green", 0x0F241A),
        new Swatch("Plum", 0x24122B),
        new Swatch("Wine", 0x2B0F14),
        new Swatch("Slate", 0x263238),
        new Swatch("Espresso", 0x2A1F16),
        new Swatch("Light gray", 0xE6E6E6),
        new Swatch("Cream", 0xF5EFE2),
        new Swatch("White", 0xFFFFFF),
    };

    private static final Swatch[] LEDE = {
        new Swatch("Usual amber", 0x55331B),
        new Swatch("Pure black", 0x000000),
        new Swatch("Charcoal", 0x2B2B2B),
        new Swatch("Navy", 0x1B2F4B),
        new Swatch("Forest", 0x1E3D2B),
        new Swatch("Teal", 0x12403F),
        new Swatch("Plum", 0x3B1F4A),
        new Swatch("Wine", 0x4A1C24),
        new Swatch("Slate", 0x37474F),
        new Swatch("Sand", 0xE9D8B9),
        new Swatch("Pale blue", 0xD6E4F5),
        new Swatch("White", 0xFFFFFF),
    };

    private static final Swatch[] HEAD = {
        new Swatch("Usual orange", 0xFFA45C),
        new Swatch("White", 0xFFFFFF),
        new Swatch("Light gray", 0xC8C8C8),
        new Swatch("Gold", 0xFDD663),
        new Swatch("Green", 0x6DD58C),
        new Swatch("Teal", 0x5ED3C7),
        new Swatch("Sky blue", 0x8AB4F8),
        new Swatch("Lavender", 0xC58AF9),
        new Swatch("Pink", 0xF28BB8),
        new Swatch("Coral red", 0xF28B82),
        new Swatch("Deep orange", 0xE8710A),
        new Swatch("Black", 0x000000),
    };

    private static final Swatch[] CARD = {
        new Swatch("Usual gray", 0x2B2B2B),
        new Swatch("Pure black", 0x000000),
        new Swatch("Charcoal", 0x1E1E1E),
        new Swatch("Graphite", 0x3A3A3A),
        new Swatch("Navy", 0x172A40),
        new Swatch("Forest", 0x173324),
        new Swatch("Plum", 0x2E1838),
        new Swatch("Wine", 0x3A161D),
        new Swatch("Slate", 0x2F3E46),
        new Swatch("Light gray", 0xE6E6E6),
        new Swatch("Cream", 0xFAF4E6),
        new Swatch("White", 0xFFFFFF),
    };

    private Look() {
    }

    static Swatch[] swatches(Part part) {
        switch (part) {
            case PAGE:
                return PAGE;
            case LEDE:
                return LEDE;
            case HEAD:
                return HEAD;
            default:
                return CARD;
        }
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("look", Context.MODE_PRIVATE);
    }

    // ---- reading ----------------------------------------------------------------

    /** Which ready color is picked; one past the last means Custom. */
    static int pick(Context context, Part part) {
        int n = prefs(context).getInt(part.key + ".pick", part.usual);
        return Math.max(0, Math.min(swatches(part).length, n));
    }

    static boolean custom(Context context, Part part) {
        return pick(context, part) == swatches(part).length;
    }

    /** Shade 0–350, strength 0–100, lightness 0–100 of the custom color. */
    static int[] hsl(Context context, Part part) {
        SharedPreferences p = prefs(context);
        int[] start = toHsl(swatches(part)[part.usual].rgb);
        return new int[] {p.getInt(part.key + ".h", start[0]), p.getInt(part.key + ".s", start[1]), p.getInt(part.key + ".l", start[2])};
    }

    /** The color now in use, 0xRRGGBB. */
    static int rgb(Context context, Part part) {
        if (custom(context, part)) {
            int[] h = hsl(context, part);
            return fromHsl(h[0], h[1], h[2]);
        }
        return swatches(part)[pick(context, part)].rgb;
    }

    /** What the color is called, for the settings screen. */
    static String name(Context context, Part part) {
        return custom(context, part) ? "Custom" : swatches(part)[pick(context, part)].name;
    }

    /** How see-through The Lede card (LEDE) or the email cards (CARD) are: 0 to 10 tenths. */
    static int see(Context context, Part part) {
        return Math.max(0, Math.min(10, prefs(context).getInt(part.key + ".see", 0)));
    }

    /** True when all the writing is black instead of white. */
    static boolean blackWriting(Context context) {
        return prefs(context).getBoolean("ink.black", false);
    }

    /** Which sound plays for a new email: 0 is Off. */
    static int sound(Context context) {
        return Math.max(0, Math.min(Sounds.NAMES.length - 1, prefs(context).getInt("sound", 0)));
    }

    // ---- changing ---------------------------------------------------------------

    /** Steps to the next or the previous ready color (or Custom), going round. */
    static void step(Context context, Part part, int by) {
        int count = swatches(part).length + 1;
        int now = pick(context, part);
        int next = ((now + by) % count + count) % count;
        SharedPreferences.Editor e = prefs(context).edit();
        // Custom starts from the color that was showing.
        if (next == swatches(part).length && !prefs(context).contains(part.key + ".h")) {
            int[] h = toHsl(swatches(part)[now == swatches(part).length ? part.usual : now].rgb);
            e.putInt(part.key + ".h", h[0]).putInt(part.key + ".s", h[1]).putInt(part.key + ".l", h[2]);
        }
        e.putInt(part.key + ".pick", next).apply();
    }

    /** Moves one of shade (0), strength (1) or lightness (2) of the custom color. */
    static void stepHsl(Context context, Part part, int which, int by) {
        int[] h = hsl(context, part);
        if (which == 0) {
            h[0] = ((h[0] + by * 10) % 360 + 360) % 360;
        } else if (which == 1) {
            h[1] = Math.max(0, Math.min(100, h[1] + by * 10));
        } else {
            h[2] = Math.max(0, Math.min(100, h[2] + by * 5));
        }
        prefs(context).edit().putInt(part.key + ".h", h[0]).putInt(part.key + ".s", h[1]).putInt(part.key + ".l", h[2]).apply();
    }

    static void stepSee(Context context, Part part, int by) {
        prefs(context).edit().putInt(part.key + ".see", Math.max(0, Math.min(10, see(context, part) + by))).apply();
    }

    static void setBlackWriting(Context context, boolean black) {
        prefs(context).edit().putBoolean("ink.black", black).apply();
    }

    static void stepSound(Context context, int by) {
        int count = Sounds.NAMES.length;
        prefs(context).edit().putInt("sound", ((sound(context) + by) % count + count) % count).apply();
    }

    /** Back to the usual colors. The sound is left as it is. */
    static void usual(Context context) {
        int sound = sound(context);
        prefs(context).edit().clear().putInt("sound", sound).apply();
    }

    // ---- for the page -----------------------------------------------------------

    /** The page's own color names and values, as JSON. */
    static String css(Context context) {
        boolean black = blackWriting(context);
        boolean usualLede = !custom(context, Part.LEDE) && pick(context, Part.LEDE) == Part.LEDE.usual;
        StringBuilder b = new StringBuilder("{");
        b.append("\"page\":\"").append(hex(rgb(context, Part.PAGE))).append("\",");
        b.append("\"tint\":\"").append(rgba(rgb(context, Part.LEDE), see(context, Part.LEDE))).append("\",");
        b.append("\"accent\":\"").append(hex(rgb(context, Part.HEAD))).append("\",");
        b.append("\"row\":\"").append(rgba(rgb(context, Part.CARD), see(context, Part.CARD))).append("\",");
        b.append("\"ink\":\"").append(black ? "#000000" : "#ffffff").append("\",");
        b.append("\"soft\":\"").append(black ? "rgba(0,0,0,0.68)" : "#c8c8c8").append("\",");
        b.append("\"on-tint\":\"").append(black ? "#000000" : (usualLede ? "#ffe7d6" : "#ffffff")).append("\",");
        b.append("\"line\":\"").append(black ? "rgba(0,0,0,0.25)" : "#444444").append("\"");
        return b.append("}").toString();
    }

    static String hex(int rgb) {
        return String.format(Locale.ROOT, "#%06x", rgb & 0xFFFFFF);
    }

    private static String rgba(int rgb, int seeTenths) {
        double alpha = (10 - seeTenths) / 10.0;
        return String.format(Locale.ROOT, "rgba(%d,%d,%d,%.1f)", (rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF, alpha);
    }

    /** The color with its see-through amount, for drawing on the TV itself (0xAARRGGBB). */
    static int argb(int rgb, int seeTenths) {
        int alpha = Math.round(255 * (10 - seeTenths) / 10f);
        return (alpha << 24) | (rgb & 0xFFFFFF);
    }

    // ---- shade, strength, lightness ------------------------------------------------

    static int fromHsl(int hue, int sat, int light) {
        double h = hue / 360.0, s = sat / 100.0, l = light / 100.0;
        double q = l < 0.5 ? l * (1 + s) : l + s - l * s;
        double p = 2 * l - q;
        int r = (int) Math.round(255 * part(p, q, h + 1 / 3.0));
        int g = (int) Math.round(255 * part(p, q, h));
        int b = (int) Math.round(255 * part(p, q, h - 1 / 3.0));
        return (r << 16) | (g << 8) | b;
    }

    private static double part(double p, double q, double t) {
        if (t < 0) t += 1;
        if (t > 1) t -= 1;
        if (t < 1 / 6.0) return p + (q - p) * 6 * t;
        if (t < 1 / 2.0) return q;
        if (t < 2 / 3.0) return p + (q - p) * (2 / 3.0 - t) * 6;
        return p;
    }

    /** Shade rounded to 10, strength to 10, lightness to 5, as the remote steps them. */
    static int[] toHsl(int rgb) {
        double r = ((rgb >> 16) & 0xFF) / 255.0, g = ((rgb >> 8) & 0xFF) / 255.0, b = (rgb & 0xFF) / 255.0;
        double max = Math.max(r, Math.max(g, b)), min = Math.min(r, Math.min(g, b));
        double l = (max + min) / 2, h = 0, s = 0;
        if (max != min) {
            double d = max - min;
            s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
            if (max == r) {
                h = (g - b) / d + (g < b ? 6 : 0);
            } else if (max == g) {
                h = (b - r) / d + 2;
            } else {
                h = (r - g) / d + 4;
            }
            h /= 6;
        }
        int hue = (int) (Math.round(h * 36) * 10) % 360;
        int sat = (int) Math.round(s * 10) * 10;
        int light = (int) Math.round(l * 20) * 5;
        return new int[] {hue, sat, light};
    }
}
