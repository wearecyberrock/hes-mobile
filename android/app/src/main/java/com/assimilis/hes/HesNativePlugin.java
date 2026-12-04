package com.assimilis.hes;

import android.accessibilityservice.AccessibilityService;
import android.app.Activity;
import android.app.AppOpsManager;
import android.app.usage.UsageStats;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Build;
import android.os.Process;
import android.provider.Settings;
import android.speech.RecognizerIntent;

import androidx.activity.result.ActivityResult;
import androidx.core.app.NotificationManagerCompat;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

@CapacitorPlugin(name = "HesNative")
public class HesNativePlugin extends Plugin {

    @PluginMethod
    public void getPermissions(PluginCall call) {
        Context ctx = getContext();
        JSObject ret = new JSObject();
        ret.put("accessibilityEnabled", HesPhoneControlService.getInstance() != null);
        ret.put("overlayPermission", SystemOverlayManager.canDrawOverlays(ctx));
        ret.put("usageStatsPermission", hasUsageStatsPermission(ctx));
        ret.put("notificationsEnabled", NotificationManagerCompat.from(ctx).areNotificationsEnabled());
        call.resolve(ret);
    }

    @PluginMethod
    public void openPermissionSettings(PluginCall call) {
        String kind = call.getString("kind", "");
        Context ctx = getContext();
        Intent intent = null;
        if ("accessibility".equals(kind)) {
            intent = new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS);
        } else if ("overlay".equals(kind) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            intent = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + ctx.getPackageName()));
        } else if ("usage_stats".equals(kind)) {
            intent = new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS);
        } else if ("notifications".equals(kind)) {
            intent = new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.getPackageName());
        }
        if (intent != null) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(intent);
        }
        JSObject ret = new JSObject();
        ret.put("opened", intent != null);
        call.resolve(ret);
    }

    @PluginMethod
    public void showSystemOverlay(PluginCall call) {
        boolean shown = SystemOverlayManager.show(
                getContext(),
                call.getString("tag", "SYSTEM"),
                call.getString("title", "SYSTEM NOTICE"),
                call.getString("body", ""),
                call.getString("severity", "info"),
                true
        );
        JSObject ret = new JSObject();
        ret.put("shown", shown);
        call.resolve(ret);
    }

    @PluginMethod
    public void dismissSystemOverlay(PluginCall call) {
        SystemOverlayManager.dismiss();
        JSObject ret = new JSObject();
        ret.put("dismissed", true);
        call.resolve(ret);
    }

    @PluginMethod
    public void syncRestrictionRules(PluginCall call) {
        JSArray rules = call.getArray("rules");
        int incomplete = call.getInt("incompleteQuestCount", 0);
        Map<String, String> map = new HashMap<>();
        if (rules != null) {
            for (int i = 0; i < rules.length(); i++) {
                JSONObject r = rules.optJSONObject(i);
                if (r != null && r.optBoolean("enabled", false)) {
                    String pkg = r.optString("packageName", "");
                    String label = r.optString("appLabel", pkg);
                    if (!pkg.isEmpty()) map.put(pkg, label);
                }
            }
        }
        HesPhoneControlService.updateRestrictions(map, incomplete);
        JSObject ret = new JSObject();
        ret.put("active", !map.isEmpty());
        call.resolve(ret);
    }

    @PluginMethod
    public void getUsageStats(PluginCall call) {
        Context ctx = getContext();
        JSArray apps = new JSArray();
        long totalMs = 0L;

        if (hasUsageStatsPermission(ctx)) {
            UsageStatsManager usm = (UsageStatsManager) ctx.getSystemService(Context.USAGE_STATS_SERVICE);
            if (usm != null) {
                Calendar cal = Calendar.getInstance();
                cal.set(Calendar.HOUR_OF_DAY, 0);
                cal.set(Calendar.MINUTE, 0);
                cal.set(Calendar.SECOND, 0);
                long start = cal.getTimeInMillis();
                long end = System.currentTimeMillis();
                List<UsageStats> list = usm.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, start, end);
                PackageManager pm = ctx.getPackageManager();
                if (list != null) {
                    for (UsageStats st : list) {
                        long fg = st.getTotalTimeInForeground();
                        if (fg < 60_000L) continue;
                        totalMs += fg;
                        String pkg = st.getPackageName();
                        String label = pkg;
                        try {
                            ApplicationInfo info = pm.getApplicationInfo(pkg, 0);
                            label = pm.getApplicationLabel(info).toString();
                        } catch (Exception ignored) {
                        }
                        JSObject item = new JSObject();
                        item.put("packageName", pkg);
                        item.put("appLabel", label);
                        item.put("minutesToday", Math.round(fg / 60000.0));
                        apps.put(item);
                    }
                }
            }
        }

        JSObject ret = new JSObject();
        ret.put("apps", apps);
        ret.put("totalMinutes", Math.round(totalMs / 60000.0));
        call.resolve(ret);
    }

    @PluginMethod
    public void executePhoneAction(PluginCall call) {
        HesPhoneControlService svc = HesPhoneControlService.getInstance();
        JSObject ret = new JSObject();
        if (svc == null) {
            ret.put("ok", false);
            ret.put("detail", "Enable HES Accessibility Service first to control the phone.");
            call.resolve(ret);
            return;
        }

        String action = call.getString("action", "");
        boolean ok = false;
        String detail = "Done";
        switch (action) {
            case "home":
                ok = svc.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME);
                detail = ok ? "Navigated HOME." : "HOME failed.";
                break;
            case "back":
                ok = svc.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK);
                detail = ok ? "Navigated BACK." : "BACK failed.";
                break;
            case "recents":
                ok = svc.performGlobalAction(AccessibilityService.GLOBAL_ACTION_RECENTS);
                detail = ok ? "Opened RECENTS." : "RECENTS failed.";
                break;
            case "tap":
                ok = svc.tap(call.getFloat("x", 500f), call.getFloat("y", 500f));
                detail = ok ? "Tapped screen." : "Tap failed.";
                break;
            case "swipe":
                ok = svc.swipe(
                        call.getFloat("x", 500f), call.getFloat("y", 1200f),
                        call.getFloat("x2", 500f), call.getFloat("y2", 400f), 300);
                detail = ok ? "Swiped." : "Swipe failed.";
                break;
            case "click_text":
                ok = svc.clickByText(call.getString("text", ""));
                detail = ok ? "Clicked matching text." : "No clickable node matched text.";
                break;
            case "input_text":
                ok = svc.inputText(call.getString("text", ""));
                detail = ok ? "Entered text." : "No focused input field.";
                break;
            case "launch_app":
                ok = svc.launchApp(call.getString("packageName", ""));
                detail = ok ? "Launched app." : "App not found.";
                break;
            case "dump_tree":
                String tree = svc.dumpUiTree();
                ret.put("tree", tree);
                ok = true;
                detail = "Captured UI tree.";
                break;
            default:
                detail = "Unknown action: " + action;
        }
        ret.put("ok", ok);
        ret.put("detail", detail);
        call.resolve(ret);
    }

    @PluginMethod
    public void startMonitorService(PluginCall call) {
        JSObject ret = new JSObject();
        ret.put("running", HesPhoneControlService.getInstance() != null);
        call.resolve(ret);
    }

    @PluginMethod
    public void stopMonitorService(PluginCall call) {
        HesPhoneControlService.updateRestrictions(new HashMap<>(), 0);
        JSObject ret = new JSObject();
        ret.put("running", false);
        call.resolve(ret);
    }

    private AudioFocusRequest audioFocusRequest;

    @PluginMethod
    public void startNativeVoice(PluginCall call) {
        try {
            Intent intent = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault());
            intent.putExtra(RecognizerIntent.EXTRA_PROMPT, "[ HES ] Speak your directive...");
            startActivityForResult(call, intent, "onVoiceResult");
        } catch (Exception e) {
            JSObject ret = new JSObject();
            ret.put("ok", false);
            ret.put("text", "");
            call.resolve(ret);
        }
    }

    @ActivityCallback
    private void onVoiceResult(PluginCall call, ActivityResult result) {
        if (call == null) return;
        JSObject ret = new JSObject();
        if (result.getResultCode() == Activity.RESULT_OK && result.getData() != null) {
            ArrayList<String> matches = result.getData().getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);
            if (matches != null && !matches.isEmpty()) {
                ret.put("ok", true);
                ret.put("text", matches.get(0));
                call.resolve(ret);
                return;
            }
        }
        ret.put("ok", false);
        ret.put("text", "");
        call.resolve(ret);
    }

    @PluginMethod
    public void setAudioDucking(PluginCall call) {
        boolean active = call.getBoolean("active", false);
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        boolean ducked = false;
        if (am != null) {
            if (active) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    AudioAttributes attrs = new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build();
                    audioFocusRequest = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                            .setAudioAttributes(attrs)
                            .build();
                    ducked = am.requestAudioFocus(audioFocusRequest) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
                }
            } else {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && audioFocusRequest != null) {
                    am.abandonAudioFocusRequest(audioFocusRequest);
                    audioFocusRequest = null;
                }
            }
        }
        JSObject ret = new JSObject();
        ret.put("ducked", ducked);
        call.resolve(ret);
    }

    private boolean hasUsageStatsPermission(Context ctx) {
        AppOpsManager appOps = (AppOpsManager) ctx.getSystemService(Context.APP_OPS_SERVICE);
        if (appOps == null) return false;
        int mode = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                ? appOps.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.getPackageName())
                : appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.getPackageName());
        return mode == AppOpsManager.MODE_ALLOWED;
    }
}
