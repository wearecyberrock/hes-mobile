package com.assimilis.hes;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.content.Intent;
import android.graphics.Path;
import android.os.Build;
import android.os.Bundle;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Full Android phone-control AccessibilityService (PrivateAgent engine) +
 * real-time foreground app watcher for HES Focus Shield restrictions.
 */
public class HesPhoneControlService extends AccessibilityService {
    private static volatile HesPhoneControlService instance;
    private static final Map<String, String> restrictedPackages = Collections.synchronizedMap(new HashMap<>());
    private static volatile int openDailyQuests = 0;
    private long lastInterceptMs = 0L;

    public static HesPhoneControlService getInstance() {
        return instance;
    }

    public static void updateRestrictions(Map<String, String> pkgToLabel, int incompleteQuests) {
        restrictedPackages.clear();
        restrictedPackages.putAll(pkgToLabel);
        openDailyQuests = incompleteQuests;
    }

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
    }

    @Override
    public void onDestroy() {
        super.onDestroy();
        if (instance == this) instance = null;
    }

    @Override
    public void onInterrupt() {
        // No-op
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event == null || event.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return;
        CharSequence pkgSeq = event.getPackageName();
        if (pkgSeq == null) return;
        String pkg = pkgSeq.toString();
        if (pkg.equals(getPackageName())) return;

        if (openDailyQuests > 0 && restrictedPackages.containsKey(pkg)) {
            long now = System.currentTimeMillis();
            if (now - lastInterceptMs < 4500L) return;
            lastInterceptMs = now;
            String label = restrictedPackages.get(pkg);
            SystemOverlayManager.show(
                    getApplicationContext(),
                    "SYSTEM // FOCUS SHIELD",
                    (label != null ? label : "APP") + " RESTRICTED",
                    openDailyQuests + " Daily Quest(s) remain incomplete. Finish your HES directives or use System Coins to unlock.",
                    "urgent",
                    true
            );
        }
    }

    public boolean tap(float x, float y) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false;
        Path path = new Path();
        path.moveTo(x, y);
        GestureDescription.StrokeDescription stroke = new GestureDescription.StrokeDescription(path, 0, 80);
        return dispatchGesture(new GestureDescription.Builder().addStroke(stroke).build(), null, null);
    }

    public boolean swipe(float x1, float y1, float x2, float y2, long durationMs) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false;
        Path path = new Path();
        path.moveTo(x1, y1);
        path.lineTo(x2, y2);
        GestureDescription.StrokeDescription stroke = new GestureDescription.StrokeDescription(path, 0, Math.max(120, durationMs));
        return dispatchGesture(new GestureDescription.Builder().addStroke(stroke).build(), null, null);
    }

    public boolean clickByText(String text) {
        AccessibilityNodeInfo root = getRootInActiveWindow();
        if (root == null || text == null || text.isEmpty()) return false;
        List<AccessibilityNodeInfo> nodes = root.findAccessibilityNodeInfosByText(text);
        if (nodes == null || nodes.isEmpty()) return false;
        for (AccessibilityNodeInfo node : nodes) {
            AccessibilityNodeInfo target = node;
            while (target != null && !target.isClickable()) {
                target = target.getParent();
            }
            if (target != null && target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
                return true;
            }
        }
        return false;
    }

    public boolean inputText(String text) {
        AccessibilityNodeInfo root = getRootInActiveWindow();
        if (root == null || text == null) return false;
        AccessibilityNodeInfo focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
        if (focused == null) return false;
        Bundle args = new Bundle();
        args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text);
        return focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args);
    }

    public boolean launchApp(String packageName) {
        if (packageName == null || packageName.isEmpty()) return false;
        Intent intent = getPackageManager().getLaunchIntentForPackage(packageName);
        if (intent == null) return false;
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivity(intent);
        return true;
    }

    public String dumpUiTree() {
        AccessibilityNodeInfo root = getRootInActiveWindow();
        if (root == null) return "(no active window)";
        StringBuilder sb = new StringBuilder();
        walkNode(root, 0, sb);
        return sb.toString();
    }

    private void walkNode(AccessibilityNodeInfo node, int depth, StringBuilder sb) {
        if (node == null || sb.length() > 8000 || depth > 14) return;
        CharSequence text = node.getText();
        CharSequence desc = node.getContentDescription();
        if ((text != null && text.length() > 0) || (desc != null && desc.length() > 0) || node.isClickable()) {
            for (int i = 0; i < depth; i++) sb.append(" ");
            sb.append(node.getClassName());
            if (text != null) sb.append(" text=\"").append(text).append("\"");
            if (desc != null) sb.append(" desc=\"").append(desc).append("\"");
            if (node.isClickable()) sb.append(" [clickable]");
            sb.append("\n");
        }
        for (int i = 0; i < node.getChildCount(); i++) {
            walkNode(node.getChild(i), depth + 1, sb);
        }
    }
}
