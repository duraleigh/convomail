package com.clayaiken.precis.tv;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.os.Bundle;
import android.text.InputFilter;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/**
 * What opens from the TV's apps: where the TV is joined to the Précis
 * helper with a code from the helper's page, and, once joined, where the
 * page can be looked at or the TV taken off again.
 */
public final class MainActivity extends Activity {
    private LinearLayout column;
    private boolean busy;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(0xFF1C1C1C);
        scroll.setFillViewport(true);
        column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setGravity(Gravity.CENTER_HORIZONTAL | Gravity.CENTER_VERTICAL);
        int side = dp(120);
        column.setPadding(side, dp(40), side, dp(40));
        scroll.addView(column, new ScrollView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        setContentView(scroll);
        draw(null);
    }

    private int dp(int n) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, n, getResources().getDisplayMetrics()));
    }

    private TextView text(String words, int size, int color) {
        TextView t = new TextView(this);
        t.setText(words);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        t.setTextColor(color);
        t.setLineSpacing(0, 1.25f);
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        at.bottomMargin = dp(14);
        column.addView(t, at);
        return t;
    }

    private Button button(String words, Runnable press) {
        Button b = new Button(this);
        b.setText(words);
        b.setAllCaps(false);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
        b.setOnClickListener(v -> press.run());
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(dp(320), ViewGroup.LayoutParams.WRAP_CONTENT);
        at.topMargin = dp(8);
        column.addView(b, at);
        return b;
    }

    /** Draws the screen for where the TV stands; [problem] is said in red when there is one. */
    private void draw(String problem) {
        column.removeAllViews();
        text("Précis", 40, Color.WHITE);
        if (Join.joined(this)) {
            text("This TV is joined to Précis.", 22, Color.WHITE);
            text("When Précis is the TV's screensaver, it shows your Précis page and keeps it up to date.", 18, 0xFFC8C8C8);
            button("Show the page now", () -> startActivity(new Intent(this, PreviewActivity.class))).requestFocus();
            button("Colors and sound", () -> startActivity(new Intent(this, SettingsActivity.class)));
            button("Take this TV off Précis", () -> {
                Join.leave(this);
                draw(null);
            });
            return;
        }
        text("Join this TV to Précis", 22, Color.WHITE);
        text("1.  On your phone or PC, open " + Join.HOST + " and sign in.\n2.  Press “Add a device”. A code of 8 letters and numbers appears.\n3.  Type the code here and press Join. It is good for 10 minutes.", 18, 0xFFC8C8C8);
        EditText code = new EditText(this);
        code.setHint("Code");
        code.setSingleLine(true);
        code.setTextSize(TypedValue.COMPLEX_UNIT_SP, 26);
        code.setTextColor(Color.WHITE);
        code.setHintTextColor(0xFF8A8A8A);
        code.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        code.setFilters(new InputFilter[] {new InputFilter.LengthFilter(16)});
        code.setImeOptions(EditorInfo.IME_ACTION_DONE);
        column.addView(code, new LinearLayout.LayoutParams(dp(320), ViewGroup.LayoutParams.WRAP_CONTENT));
        TextView said = text(problem == null ? "" : problem, 18, 0xFFF28B82);
        Button join = button("Join", () -> join(code.getText().toString()));
        column.removeView(said);
        column.addView(said);
        code.setOnEditorActionListener((v, action, event) -> {
            if (action == EditorInfo.IME_ACTION_DONE) {
                join.requestFocus();
            }
            return false;
        });
        code.requestFocus();
    }

    private void join(String code) {
        if (busy) {
            return;
        }
        if (code.trim().isEmpty()) {
            draw("Type the code from the helper's page first.");
            return;
        }
        busy = true;
        new Thread(() -> {
            String problem = Join.join(this, code);
            runOnUiThread(() -> {
                busy = false;
                if (!isFinishing() && !isDestroyed()) {
                    draw(problem);
                }
            });
        }).start();
    }
}
