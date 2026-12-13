package com.assimilis.hes

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Runs a command in Termux through its official RUN_COMMAND intent and hands the result (stdout, stderr, exit code)
 * back to Dart. HES uses it to launch the owner's own agent CLIs (Claude Code, Gemini CLI, Codex), logged in by the
 * owner inside Termux. HES never sees or stores their logins.
 *
 * Needs: Termux installed (F-Droid or GitHub build), `allow-external-apps = true` in ~/.termux/termux.properties, and
 * the "Run commands in Termux environment" permission granted to HES (Android asks once).
 */
object TermuxBridge {
    const val PKG = "com.termux"
    const val PERMISSION = "com.termux.permission.RUN_COMMAND"
    const val ACTION_RESULT = "com.assimilis.hes.TERMUX_RESULT"
    private const val REQ = 7311
    private val pending = ConcurrentHashMap<Int, MethodChannel.Result>()
    private val nextId = AtomicInteger(1)

    fun installed(ctx: Context): Boolean = runCatching { ctx.packageManager.getPackageInfo(PKG, 0); true }.getOrDefault(false)

    fun permitted(ctx: Context): Boolean = ContextCompat.checkSelfPermission(ctx, PERMISSION) == PackageManager.PERMISSION_GRANTED

    fun requestPermission(activity: Activity) = ActivityCompat.requestPermissions(activity, arrayOf(PERMISSION), REQ)

    /** Starts [path] with [args] in Termux, in the background. [result] gets a map once the command ends. */
    fun run(ctx: Context, path: String, args: List<String>, workdir: String?, stdin: String?, timeoutMs: Long, result: MethodChannel.Result) {
        if (!installed(ctx)) { result.error("TERMUX_MISSING", "Termux is not installed", null); return }
        if (!permitted(ctx)) { result.error("TERMUX_PERMISSION", "HES may not run commands in Termux yet", null); return }
        val id = nextId.getAndIncrement()
        val back = Intent(ctx, TermuxResultReceiver::class.java).setAction(ACTION_RESULT).putExtra("hes_id", id)
        val flags = PendingIntent.FLAG_ONE_SHOT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val pi = PendingIntent.getBroadcast(ctx, id, back, flags)
        val i = Intent()
            .setClassName(PKG, "com.termux.app.RunCommandService")
            .setAction("com.termux.RUN_COMMAND")
            .putExtra("com.termux.RUN_COMMAND_PATH", path)
            .putExtra("com.termux.RUN_COMMAND_ARGUMENTS", args.toTypedArray())
            .putExtra("com.termux.RUN_COMMAND_BACKGROUND", true)
            .putExtra("com.termux.RUN_COMMAND_PENDING_INTENT", pi)
        if (workdir != null) i.putExtra("com.termux.RUN_COMMAND_WORKDIR", workdir)
        if (stdin != null) i.putExtra("com.termux.RUN_COMMAND_STDIN", stdin)
        pending[id] = result
        try {
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        } catch (e: Exception) {
            pending.remove(id)
            result.error("TERMUX_START", e.message ?: e.toString(), null)
            return
        }
        // A command that never answers (Termux killed, phone asleep) must not leave Dart waiting forever.
        Handler(Looper.getMainLooper()).postDelayed({
            pending.remove(id)?.error("TERMUX_TIMEOUT", "Termux did not answer in ${timeoutMs / 1000} s", null)
        }, timeoutMs)
    }

    fun deliver(id: Int, map: Map<String, Any?>) {
        pending.remove(id)?.success(map)
    }
}

/** Receives the result bundle Termux sends back through our PendingIntent. */
class TermuxResultReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val id = intent.getIntExtra("hes_id", 0)
        val b = intent.getBundleExtra("result")
        TermuxBridge.deliver(id, mapOf(
            "stdout" to (b?.getString("stdout") ?: ""),
            "stderr" to (b?.getString("stderr") ?: ""),
            "exitCode" to (if (b != null && b.containsKey("exitCode")) b.getInt("exitCode") else -1),
            "err" to (b?.getInt("err") ?: 0),
            "errmsg" to (b?.getString("errmsg") ?: ""),
        ))
    }
}
