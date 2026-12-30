package com.clayaiken.precis.tv;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.function.IntConsumer;

/**
 * The screensaver's colors and sound, worked with the remote: up and down
 * move between the lines, left and right change the one you are on. A
 * small copy of the page on the right shows each change at once.
 */
public final class SettingsActivity extends Activity {
    private static final int SCREEN = 0xFF1C1C1C;
    private static final int LINE = 0xFF2B2B2B;
    private static final int LINE_ON = 0xFF45403B;
    private static final int ORANGE = 0xFFFFA45C;

    private LinearLayout column;
    private ScrollView scroll;
    private FrameLayout preview;
    private String focused = Look.Part.PAGE.key;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout two = new LinearLayout(this);
        two.setOrientation(LinearLayout.HORIZONTAL);
        two.setBackgroundColor(SCREEN);
        two.setPadding(dp(48), dp(32), dp(48), dp(32));

        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(0, 0, dp(32), dp(16));
        scroll.addView(column, new ScrollView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        two.addView(scroll, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1.1f));

        preview = new FrameLayout(this);
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        two.addView(preview, at);
        setContentView(two);
        draw();
    }

    private int dp(float n) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, n, getResources().getDisplayMetrics()));
    }

    // ---- the list on the left ---------------------------------------------------------

    private void draw() {
        column.removeAllViews();
        words("Screensaver colors and sound", 30, Color.WHITE, 0, 4);
        words("Up and down to move. Left and right to change.", 16, 0xFFC8C8C8, 0, 16);

        for (Look.Part part : Look.Part.values()) {
            color(part);
            if (part == Look.Part.LEDE || part == Look.Part.CARD) {
                int see = Look.see(this, part);
                line(part.key + ".see", part.words + ": see-through", see == 0 ? "0% (solid)" : (see == 10 ? "100% (clear)" : see * 10 + "%"), null,
                        by -> Look.stepSee(this, part, by), null);
            }
        }
        boolean black = Look.blackWriting(this);
        line("ink", "Writing", black ? "Black" : "White", black ? 0x000000 : 0xFFFFFF, by -> Look.setBlackWriting(this, !Look.blackWriting(this)), null);

        words("Sound", 18, ORANGE, 18, 6);
        line("sound", "Sound for a new email", Sounds.NAMES[Look.sound(this)], null, by -> {
            Look.stepSound(this, by);
            Sounds.play(Look.sound(this));
        }, () -> Sounds.play(Look.sound(this)));
        words("Plays when a new email comes into Needs you or Good to know, from 06:00 to 20:00, at the TV's own volume.", 15, 0xFFC8C8C8, 2, 14);

        line("usual", "Back to the usual colors", "", null, null, () -> {
            Look.usual(this);
            draw();
        });
        line("show", "Show the page now", "", null, null, () -> startActivity(new Intent(this, PreviewActivity.class)));

        drawPreview();
        View again = column.findViewWithTag(focused);
        (again != null ? again : column.findViewWithTag(Look.Part.PAGE.key)).requestFocus();
    }

    /** A color line; with Custom picked, its shade, strength and lightness lines under it. */
    private void color(Look.Part part) {
        if (part == Look.Part.PAGE) {
            words("Colors", 18, ORANGE, 0, 6);
        }
        line(part.key, part.words, Look.name(this, part), Look.rgb(this, part), by -> Look.step(this, part, by), null);
        if (Look.custom(this, part)) {
            int[] h = Look.hsl(this, part);
            line(part.key + ".h", "      Shade", h[0] + "°", Look.fromHsl(h[0], 100, 50), by -> Look.stepHsl(this, part, 0, by), null);
            line(part.key + ".s", "      Strength", h[1] + "%", null, by -> Look.stepHsl(this, part, 1, by), null);
            line(part.key + ".l", "      Lightness", h[2] + "%", null, by -> Look.stepHsl(this, part, 2, by), null);
        }
    }

    private TextView words(String text, int size, int color, int top, int bottom) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        t.setTextColor(color);
        t.setLineSpacing(0, 1.2f);
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        at.topMargin = dp(top);
        at.bottomMargin = dp(bottom);
        column.addView(t, at);
        return t;
    }

    /**
     * One line of the list. [change] runs for left (-1) and right (+1);
     * [press] for the remote's middle button (when there is none, it is the
     * same as right).
     */
    private void line(String tag, String label, String value, Integer swatch, IntConsumer change, Runnable press) {
        LinearLayout row = new LinearLayout(this);
        row.setTag(tag);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(18), dp(12), dp(18), dp(12));
        row.setFocusable(true);
        row.setBackground(box(LINE, 10, 0));
        row.setOnFocusChangeListener((v, on) -> {
            v.setBackground(on ? box(LINE_ON, 10, ORANGE) : box(LINE, 10, 0));
            if (on) {
                focused = tag;
            }
        });

        TextView name = new TextView(this);
        name.setText(label);
        name.setTextSize(TypedValue.COMPLEX_UNIT_SP, 19);
        name.setTextColor(Color.WHITE);
        row.addView(name, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        if (swatch != null) {
            View chip = new View(this);
            chip.setBackground(box(0xFF000000 | swatch, 6, 0xFF8A8A8A));
            LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(dp(30), dp(30));
            at.rightMargin = dp(12);
            row.addView(chip, at);
        }
        if (change != null) {
            TextView shown = new TextView(this);
            shown.setText("‹   " + value + "   ›");
            shown.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
            shown.setTextColor(0xFFE0E0E0);
            row.addView(shown, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        }

        row.setOnKeyListener((v, key, event) -> {
            if (event.getAction() != KeyEvent.ACTION_DOWN) {
                return false;
            }
            if (change != null && (key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT)) {
                change.accept(key == KeyEvent.KEYCODE_DPAD_LEFT ? -1 : 1);
                draw();
                return true;
            }
            if (key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER || key == KeyEvent.KEYCODE_NUMPAD_ENTER) {
                if (press != null) {
                    press.run();
                } else if (change != null) {
                    change.accept(1);
                    draw();
                }
                return true;
            }
            return false;
        });
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        at.bottomMargin = dp(6);
        column.addView(row, at);
    }

    private GradientDrawable box(int color, float radius, int edge) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(dp(radius));
        if (edge != 0) {
            g.setStroke(dp(2), edge);
        }
        return g;
    }

    // ---- the small copy of the page on the right ----------------------------------------

    private void drawPreview() {
        preview.removeAllViews();
        boolean black = Look.blackWriting(this);
        boolean usualLede = !Look.custom(this, Look.Part.LEDE) && Look.pick(this, Look.Part.LEDE) == Look.Part.LEDE.usual;
        int ink = black ? Color.BLACK : Color.WHITE;
        int soft = black ? 0xAD000000 : 0xFFC8C8C8;
        int onTint = black ? Color.BLACK : (usualLede ? 0xFFFFE7D6 : Color.WHITE);

        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setPadding(dp(26), dp(22), dp(26), dp(22));
        page.setBackground(box(0xFF000000 | Look.rgb(this, Look.Part.PAGE), 14, 0xFF5A5A5A));

        TextView hello = text("Good afternoon", 22, ink, true);
        page.addView(hello);
        TextView date = text("A copy of the screensaver, to see your colors", 12, soft, false);
        LinearLayout.LayoutParams under = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        under.bottomMargin = dp(14);
        page.addView(date, under);

        LinearLayout lede = new LinearLayout(this);
        lede.setOrientation(LinearLayout.VERTICAL);
        lede.setPadding(dp(16), dp(12), dp(16), dp(14));
        lede.setBackground(box(Look.argb(Look.rgb(this, Look.Part.LEDE), Look.see(this, Look.Part.LEDE)), 12, 0));
        lede.addView(text("✦  The Lede", 12, onTint, true));
        lede.addView(text("Renee needs your yes or no on the spring dates, and Sam moved the load-in to 3 PM.", 16, onTint, false));
        LinearLayout.LayoutParams ledeAt = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        ledeAt.bottomMargin = dp(16);
        page.addView(lede, ledeAt);

        heading(page, "Needs you");
        card(page, "RC", 0xFF5B6ABF, "Renee Calloway", "Say yes or no to the spring dates.", ink, soft);
        card(page, "JL", 0xFF2E7D6B, "Jordan Lee", "Send the signed form back.", ink, soft);
        heading(page, "Good to know");
        card(page, "SO", 0xFFA8643C, "Sam Ortiz", "The load-in moved to 3 PM.", ink, soft);

        FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER_VERTICAL);
        preview.addView(page, at);
    }

    private TextView text(String words, int size, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(words);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        t.setTextColor(color);
        t.setLineSpacing(0, 1.2f);
        if (bold) {
            t.setTypeface(Typeface.DEFAULT_BOLD);
        }
        return t;
    }

    private void heading(LinearLayout page, String words) {
        TextView h = text(words, 13, 0xFF000000 | Look.rgb(this, Look.Part.HEAD), true);
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        at.topMargin = dp(4);
        at.bottomMargin = dp(6);
        at.leftMargin = dp(4);
        page.addView(h, at);
    }

    private void card(LinearLayout page, String letters, int avatar, String name, String line, int ink, int soft) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(12), dp(9), dp(12), dp(9));
        row.setBackground(box(Look.argb(Look.rgb(this, Look.Part.CARD), Look.see(this, Look.Part.CARD)), 10, 0));

        TextView av = text(letters, 12, Color.WHITE, true);
        av.setGravity(Gravity.CENTER);
        GradientDrawable circle = new GradientDrawable();
        circle.setShape(GradientDrawable.OVAL);
        circle.setColor(avatar);
        av.setBackground(circle);
        LinearLayout.LayoutParams avAt = new LinearLayout.LayoutParams(dp(30), dp(30));
        avAt.rightMargin = dp(10);
        row.addView(av, avAt);

        LinearLayout words = new LinearLayout(this);
        words.setOrientation(LinearLayout.VERTICAL);
        words.addView(text(name, 14, ink, true));
        words.addView(text(line, 13, soft, false));
        row.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        at.bottomMargin = dp(3);
        page.addView(row, at);
    }
}
