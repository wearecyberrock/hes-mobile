package com.assimilis.hes;

import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Renders native Manhwa-style [ SYSTEM ] floating panels over other Android apps
 * via SYSTEM_ALERT_WINDOW (for Focus Shields, Urgent Quests, and Penalty Warnings).
 */
public final class SystemOverlayManager {
    private static View currentView;
    private static WindowManager windowManager;
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

    private SystemOverlayManager() {}

    public static boolean canDrawOverlays(Context context) {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context);
    }

    public static boolean show(
            Context context,
            String tag,
            String title,
            String body,
            String severity,
            boolean showReturnToHes
    ) {
        if (!canDrawOverlays(context)) return false;

        mainHandler.post(() -> {
            dismissInternal();
            Context appCtx = context.getApplicationContext();
            windowManager = (WindowManager) appCtx.getSystemService(Context.WINDOW_SERVICE);
            if (windowManager == null) return;

            int accent = Color.parseColor("#5EE7FF");
            if ("urgent".equalsIgnoreCase(severity)) accent = Color.parseColor("#EF4444");
            else if ("gold".equalsIgnoreCase(severity)) accent = Color.parseColor("#F5B942");

            LinearLayout root = new LinearLayout(appCtx);
            root.setOrientation(LinearLayout.VERTICAL);
            root.setGravity(Gravity.CENTER);
            root.setBackgroundColor(Color.parseColor("#CC050812"));
            int padOuter = dp(appCtx, 22);
            root.setPadding(padOuter, padOuter, padOuter, padOuter);

            LinearLayout card = new LinearLayout(appCtx);
            card.setOrientation(LinearLayout.VERTICAL);
            int padCard = dp(appCtx, 20);
            card.setPadding(padCard, padCard, padCard, padCard);
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(Color.parseColor("#EB0A1020"));
            bg.setStroke(dp(appCtx, 2), accent);
            bg.setCornerRadius(dp(appCtx, 3));
            card.setBackground(bg);

            TextView tagView = new TextView(appCtx);
            tagView.setText("[ " + (tag != null ? tag.toUpperCase() : "SYSTEM") + " ]");
            tagView.setTextColor(accent);
            tagView.setTextSize(11f);
            tagView.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
            card.addView(tagView);

            TextView titleView = new TextView(appCtx);
            titleView.setText((title != null ? title : "SYSTEM DIRECTIVE").toUpperCase());
            titleView.setTextColor(Color.WHITE);
            titleView.setTextSize(19f);
            titleView.setTypeface(Typeface.SANS_SERIF, Typeface.BOLD);
            titleView.setPadding(0, dp(appCtx, 8), 0, dp(appCtx, 8));
            card.addView(titleView);

            View divider = new View(appCtx);
            divider.setBackgroundColor(accent);
            divider.setAlpha(0.45f);
            LinearLayout.LayoutParams divLp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, dp(appCtx, 1));
            divLp.bottomMargin = dp(appCtx, 12);
            card.addView(divider, divLp);

            TextView bodyView = new TextView(appCtx);
            bodyView.setText(body != null ? body : "Complete your HES directive to lift this shield.");
            bodyView.setTextColor(Color.parseColor("#DCEBFF"));
            bodyView.setTextSize(14f);
            bodyView.setPadding(0, 0, 0, dp(appCtx, 18));
            card.addView(bodyView);

            LinearLayout btnRow = new LinearLayout(appCtx);
            btnRow.setOrientation(LinearLayout.HORIZONTAL);
            btnRow.setGravity(Gravity.END);

            if (showReturnToHes) {
                Button openHes = makeButton(appCtx, "OPEN HES", accent, true);
                openHes.setOnClickListener(v -> {
                    dismissInternal();
                    Intent launch = appCtx.getPackageManager().getLaunchIntentForPackage(appCtx.getPackageName());
                    if (launch != null) {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                        appCtx.startActivity(launch);
                    }
                });
                btnRow.addView(openHes);
            }

            Button closeBtn = makeButton(appCtx, "BYPASS / CLOSE", Color.parseColor("#94A3B8"), false);
            LinearLayout.LayoutParams closeLp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            closeLp.leftMargin = dp(appCtx, 10);
            closeBtn.setOnClickListener(v -> dismissInternal());
            btnRow.addView(closeBtn, closeLp);

            card.addView(btnRow);
            root.addView(card, new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

            int layoutType = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                    : WindowManager.LayoutParams.TYPE_PHONE;

            WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.MATCH_PARENT,
                    layoutType,
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT
            );
            params.gravity = Gravity.CENTER;

            try {
                windowManager.addView(root, params);
                currentView = root;
            } catch (Exception ignored) {
                currentView = null;
            }
        });
        return true;
    }

    public static void dismiss() {
        mainHandler.post(SystemOverlayManager::dismissInternal);
    }

    private static void dismissInternal() {
        if (currentView != null && windowManager != null) {
            try {
                windowManager.removeView(currentView);
            } catch (Exception ignored) {
            }
        }
        currentView = null;
    }

    private static Button makeButton(Context ctx, String text, int accent, boolean primary) {
        Button b = new Button(ctx);
        b.setText(text);
        b.setTextSize(11f);
        b.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        b.setTextColor(primary ? Color.WHITE : accent);
        GradientDrawable d = new GradientDrawable();
        d.setColor(primary ? Color.argb(65, Color.red(accent), Color.green(accent), Color.blue(accent)) : Color.TRANSPARENT);
        d.setStroke(dp(ctx, 1), accent);
        b.setBackground(d);
        int ph = dp(ctx, 14);
        int pv = dp(ctx, 8);
        b.setPadding(ph, pv, ph, pv);
        return b;
    }

    private static int dp(Context ctx, int value) {
        return Math.round(value * ctx.getResources().getDisplayMetrics().density);
    }
}
