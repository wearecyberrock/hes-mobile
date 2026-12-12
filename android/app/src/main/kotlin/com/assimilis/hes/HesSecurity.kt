package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper
import android.os.UserHandle
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/**
 * HES Security: app locks with the owner's PIN (drawn by the accessibility service, so they hold while HES is closed),
 * sealed locks that cannot be lifted before a date (a PIN you may forget, on purpose), lock-now, a loud theft alarm,
 * and a log of intruder signs (wrong PINs, failed screen unlocks) the Dart side turns into an owner-confidence score.
 *
 * The config comes from Dart as JSON: {"pinHash","salt","apps":[pkg],"sealed":{pkg:untilMs},"graceMin":5,
 * "theftHash", "lockAllAfterWrong":3}. Only hashes are stored: SHA-256 of salt + PIN, hex.
 */
object HesSecurity {
    const val PREFS = "hes_security"
    private const val KEY_CONFIG = "config"
    private const val KEY_REPORTS = "reports"
    private val main = Handler(Looper.getMainLooper())
    private val unlockedUntil = HashMap<String, Long>()
    private var overlay: View? = null
    private var overlayPkg: String? = null
    private var shownAt = 0L
    private var alarm: MediaPlayer? = null

    /** Never locked: calls and emergency, so a locked phone can still call for help. */
    private fun neverLock(pkg: String): Boolean {
        val p = pkg.lowercase()
        return p == "com.assimilis.hes" || p.contains("dialer") || p.contains("incallui") || p.contains("emergency") || p == "com.android.phone" || p == "com.android.systemui"
    }

    fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun config(c: Context): JSONObject = runCatching { JSONObject(prefs(c).getString(KEY_CONFIG, "{}") ?: "{}") }.getOrElse { JSONObject() }

    fun push(c: Context, json: String) {
        prefs(c).edit().putString(KEY_CONFIG, json).apply()
    }

    fun hash(salt: String, secret: String): String =
        MessageDigest.getInstance("SHA-256").digest((salt + secret.trim()).toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    fun checkPin(c: Context, pin: String): Boolean {
        val cfg = config(c)
        val want = cfg.optString("pinHash")
        return want.isNotEmpty() && hash(cfg.optString("salt"), pin) == want
    }

    /** A theft command's secret ("HES LOCK <secret>"). */
    fun checkTheftSecret(c: Context, secret: String): Boolean {
        val cfg = config(c)
        val want = cfg.optString("theftHash")
        return want.isNotEmpty() && hash(cfg.optString("salt"), secret.lowercase()) == want
    }

    fun report(c: Context, kind: String, detail: String) {
        val p = prefs(c)
        val arr = runCatching { JSONArray(p.getString(KEY_REPORTS, "[]")) }.getOrElse { JSONArray() }
        arr.put(JSONObject().put("at", System.currentTimeMillis()).put("kind", kind).put("detail", detail))
        while (arr.length() > 200) arr.remove(0)
        p.edit().putString(KEY_REPORTS, arr.toString()).apply()
        runCatching { main.post { HesChannel.channel?.invokeMethod("securityEvent", kind) } }
    }

    fun drainReports(c: Context): String {
        val p = prefs(c)
        val raw = p.getString(KEY_REPORTS, "[]") ?: "[]"
        p.edit().putString(KEY_REPORTS, "[]").apply()
        return raw
    }

    // ── App locks ──

    fun isLocked(c: Context, pkg: String): Boolean {
        if (neverLock(pkg)) return false
        val cfg = config(c)
        if (cfg.optString("pinHash").isEmpty() && cfg.optJSONObject("sealed")?.has(pkg) != true) return false
        val apps = cfg.optJSONArray("apps") ?: return false
        var hit = false
        for (i in 0 until apps.length()) if (apps.optString(i) == pkg) hit = true
        if (!hit) return false
        return (unlockedUntil[pkg] ?: 0L) < System.currentTimeMillis()
    }

    /** A sealed lock cannot be opened at all until its date, PIN or not. */
    fun sealedUntil(c: Context, pkg: String): Long = config(c).optJSONObject("sealed")?.optLong(pkg, 0L) ?: 0L

    /** Called by the accessibility service for every window change. */
    fun onForeground(service: AccessibilityService, pkg: String?) {
        if (pkg == null) return
        // The keyboard and the notification shade sit on top of the locked app: the lock stays.
        if (pkg == overlayPkg || pkg.contains("inputmethod") || pkg.contains("keyboard") || pkg == "com.android.systemui") return
        // The lock's own window reports as HES for a moment; after that, HES in front (e.g. as the home screen) clears it.
        if (overlay != null && (pkg != "com.assimilis.hes" || System.currentTimeMillis() - shownAt > 1500)) hide(service)
        if (!isLocked(service, pkg)) return
        main.post { show(service, pkg) }
    }

    private fun dp(c: Context, v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.resources.displayMetrics).toInt()

    private fun label(c: Context, pkg: String): String =
        runCatching { c.packageManager.getApplicationLabel(c.packageManager.getApplicationInfo(pkg, 0)).toString() }.getOrDefault(pkg)

    private fun show(service: AccessibilityService, pkg: String) {
        if (overlay != null && overlayPkg == pkg) return
        hide(service)
        val wm = service.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val name = label(service, pkg)
        val sealed = sealedUntil(service, pkg)
        val root = LinearLayout(service).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F2070A12"))
            setPadding(dp(service, 28f), dp(service, 28f), dp(service, 28f), dp(service, 28f))
        }
        fun text(t: String, size: Float, color: String, bold: Boolean = false) = TextView(service).apply {
            this.text = t; setTextColor(Color.parseColor(color)); textSize = size; gravity = Gravity.CENTER
            typeface = if (bold) Typeface.create(Typeface.MONOSPACE, Typeface.BOLD) else Typeface.MONOSPACE
            setPadding(0, dp(service, 6f), 0, dp(service, 6f))
        }
        root.addView(text("[ SYSTEM // LOCK ]", 12f, "#38BDF8", true))
        root.addView(text(name.uppercase(), 22f, "#E6EDF3", true))
        val status = text("", 12f, "#F87171")
        if (sealed > System.currentTimeMillis()) {
            val days = ((sealed - System.currentTimeMillis()) / 86_400_000L) + 1
            root.addView(text("Sealed by you. It opens in $days day${if (days == 1L) "" else "s"}. No PIN opens it sooner.", 14f, "#FBBF24"))
        } else {
            root.addView(text("Enter your HES PIN", 14f, "#94A3B8"))
            val pin = EditText(service).apply {
                inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD
                setTextColor(Color.WHITE); textSize = 24f; gravity = Gravity.CENTER
                setBackgroundColor(Color.parseColor("#1A38BDF8"))
            }
            root.addView(pin, LinearLayout.LayoutParams(dp(service, 220f), LinearLayout.LayoutParams.WRAP_CONTENT))
            root.addView(status)
            root.addView(Button(service).apply {
                text = "UNLOCK"
                setOnClickListener {
                    if (checkPin(service, pin.text.toString())) {
                        unlockedUntil[pkg] = System.currentTimeMillis() + config(service).optInt("graceMin", 5) * 60_000L
                        prefs(service).edit().putInt("wrong", 0).apply()
                        hide(service)
                    } else {
                        val wrong = prefs(service).getInt("wrong", 0) + 1
                        prefs(service).edit().putInt("wrong", wrong).apply()
                        pin.setText("")
                        status.text = "Wrong PIN ($wrong)"
                        report(service, "wrong_pin", "$name: wrong PIN, attempt $wrong")
                        if (wrong >= config(service).optInt("lockAllAfterWrong", 3)) {
                            report(service, "intruder", "$wrong wrong PINs in a row on $name: the screen was locked")
                            hide(service)
                            lockNow(service)
                        }
                    }
                }
            })
        }
        root.addView(Button(service).apply {
            text = "GO HOME"
            setOnClickListener { hide(service); service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME) }
        })
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        )
        runCatching { wm.addView(root, lp); overlay = root; overlayPkg = pkg; shownAt = System.currentTimeMillis() }
    }

    fun hide(c: Context) {
        val v = overlay ?: return
        runCatching { (c.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v) }
        overlay = null
        overlayPkg = null
    }

    // ── Lock now, theft alarm ──

    fun admin(c: Context) = ComponentName(c, HesAdmin::class.java)

    fun adminOn(c: Context): Boolean = (c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager).isAdminActive(admin(c))

    /** Locks the screen: device admin when allowed, else Phone Control's lock-screen action. */
    fun lockNow(c: Context): Boolean {
        if (adminOn(c)) return runCatching { (c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager).lockNow(); true }.getOrDefault(false)
        val s = AgentAccessibilityService.instance ?: return false
        return s.performGlobalAction(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN)
    }

    /** A loud alarm at full alarm volume, through silent mode, for [seconds]. */
    fun alarm(c: Context, on: Boolean, seconds: Int = 90) {
        main.post {
            runCatching { alarm?.stop(); alarm?.release() }
            alarm = null
            if (!on) return@post
            runCatching {
                val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM) ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                alarm = MediaPlayer().apply {
                    setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    setDataSource(c, uri)
                    isLooping = true
                    prepare()
                    start()
                }
                main.postDelayed({ alarm(c, false) }, seconds * 1000L)
            }
        }
    }
}

/** Device admin: lets HES lock the screen at once and see failed screen unlocks (a sign someone else has the phone). */
class HesAdmin : DeviceAdminReceiver() {
    override fun onPasswordFailed(context: Context, intent: Intent, user: UserHandle) {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val n = runCatching { dpm.currentFailedPasswordAttempts }.getOrDefault(0)
        HesSecurity.report(context, "unlock_failed", "Failed screen unlock ($n in a row)")
    }

    override fun onPasswordSucceeded(context: Context, intent: Intent, user: UserHandle) {
        HesSecurity.prefs(context).edit().putLong("lastUnlockOk", System.currentTimeMillis()).apply()
    }
}
