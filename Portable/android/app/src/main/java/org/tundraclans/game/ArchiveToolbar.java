package org.tundraclans.game;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.graphics.drawable.StateListDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;

/** Navigation for the native shell around the archived board. */
final class ArchiveToolbar extends LinearLayout {
    private static final int PAPER = 0xfff0e6d3;
    private static final int GOLD = 0xffe6b272;
    private final Button back;
    private final Button transfer;
    private final View space;

    ArchiveToolbar(Context context, Runnable camp, Runnable importSave) {
        super(context);
        setBackgroundColor(0xff142b28);
        setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        setPaddingRelative(dp(8), dp(2), dp(8), dp(2));
        back = action(R.string.archive_back, R.drawable.archive_camp_arrow, PAPER, camp);
        transfer = action(R.string.archive_import, R.drawable.archive_import_arrow, GOLD, importSave);
        space = new View(context);
        space.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(back, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
        addView(space, new LayoutParams(0, 0, 1));
        addView(transfer, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private GradientDrawable rounded(int fill) {
        GradientDrawable background = new GradientDrawable();
        background.setColor(fill);
        background.setCornerRadius(dp(9));
        return background;
    }

    private Button action(int title, int icon, int ink, Runnable run) {
        Button button = new Button(getContext(), null, android.R.attr.borderlessButtonStyle);
        button.setText(title);
        button.setAllCaps(false);
        button.setSingleLine(false);
        button.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        button.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        button.setTextColor(ink);
        button.setMinWidth(dp(48));
        button.setMinHeight(dp(48));
        button.setMinimumWidth(dp(48));
        button.setMinimumHeight(dp(48));
        button.setLetterSpacing(0f);
        button.setPaddingRelative(dp(6), dp(3), dp(6), dp(3));
        Drawable glyph = getContext().getDrawable(icon).mutate();
        glyph.setTint(ink);
        button.setCompoundDrawablesRelativeWithIntrinsicBounds(glyph, null, null, null);
        button.setCompoundDrawablePadding(dp(6));
        GradientDrawable focus = rounded(0xff29413a);
        focus.setStroke(dp(1), GOLD);
        StateListDrawable surface = new StateListDrawable();
        surface.addState(new int[]{android.R.attr.state_focused}, focus);
        surface.addState(new int[0], rounded(Color.TRANSPARENT));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33e6b272),
                surface, rounded(Color.WHITE)));
        button.setStateListAnimator(null);
        button.setOnClickListener(v -> run.run());
        return button;
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        int free = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED);
        back.measure(free, free);
        transfer.measure(free, free);
        // Measure the actual translations and current system text scaling. Only
        // stack when two complete native targets will not fit the safe width.
        boolean stack = MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED
                && back.getMeasuredWidth() + transfer.getMeasuredWidth() + dp(8)
                > MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
        setOrientation(stack ? VERTICAL : HORIZONTAL);
        space.setVisibility(stack ? GONE : VISIBLE);
        super.onMeasure(widthSpec, heightSpec);
    }
}
