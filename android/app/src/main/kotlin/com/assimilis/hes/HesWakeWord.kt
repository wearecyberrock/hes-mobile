package com.assimilis.hes

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.NotificationCompat
import java.util.Locale

/**
 * Microphone foreground service backing [HesWakeWord] so Android 14+ allows background
 * speech recognition without `logFgsApiBegin: FGS Logger Transaction failed, -129`.
 */
class HesWakeWordService : Service() {
    companion object {
        private const val CH_ID = "hes_wake_word_fgs"
        private const val NOTIF_ID = 7950
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private val power = object : android.content.BroadcastReceiver() {
        override fun onReceive(c: Context?, i: Intent?) = HesWakeWord.onPower(c ?: this@HesWakeWordService)
    }

    override fun onCreate() {
        super.onCreate()
        val f = android.content.IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
        }
        runCatching { registerReceiver(power, f) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CH_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CH_ID, "HES Wake-Word Listener", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Keeps offline \"Hey HES\" wake-word detection active"
                    setSound(null, null)
                }
            )
        }
        val notif = NotificationCompat.Builder(this, CH_ID)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("HES Core Listening")
            .setContentText("Say \"Hey HES\" or \"Arise\" anytime.")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIF_ID, notif)
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        runCatching { unregisterReceiver(power) }
        runCatching { stopForeground(STOP_FOREGROUND_REMOVE) }
        super.onDestroy()
    }
}

/**
 * Offline-preferring "Hey HES" wake-word listener using Android's on-device SpeechRecognizer
 * (prefers `createOnDeviceSpeechRecognizer` on Android 12+ with fallback to `EXTRA_PREFER_OFFLINE`).
 *
 * When a wake phrase ("hey hes", "ok hes", "hey system", "arise") is heard:
 * - Vibrates a crisp confirmation pulse
 * - Brings HES to the foreground if backgrounded
 * - Emits `wakeWord` on [HesChannel] with `{phrase, command}` so "Hey HES put phone on silent"
 *   runs immediately and bare "Hey HES" activates the Core mic / Hands-Free Voice Loop.
 */
object HesWakeWord {
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private var recognizer: SpeechRecognizer? = null
    private var appCtx: Context? = null

    @Volatile var enabled = false
        private set
    @Volatile var paused = false
        private set
    @Volatile private var phrases: List<String> = listOf("hey hes", "ok hes", "hey hess", "hey system", "arise")
    @Volatile private var lastTriggerMs = 0L
    @Volatile private var consecutiveErrors = 0

    private val restartTask = Runnable {
        if (enabled && !paused) startListeningInternal()
    }

    /** With the screen off and no charger the microphone rests: listening all night is what empties a battery. */
    @Volatile private var asleep = false
    @Volatile private var always = false

    fun rests(lit: Boolean, charging: Boolean, always: Boolean) = !lit && !charging && !always

    fun onPower(c: Context) {
        val lit = (c.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager)?.isInteractive != false
        val charging = (c.getSystemService(Context.BATTERY_SERVICE) as? android.os.BatteryManager)?.isCharging == true
        val now = rests(lit, charging, always)
        if (now == asleep) return
        asleep = now
        main.removeCallbacks(restartTask)
        if (now) main.post { destroyInternal() } else main.postDelayed(restartTask, 400)
    }

    fun start(ctx: Context, customPhrases: List<String>? = null, listenAlways: Boolean = false): String? {
        val c = ctx.applicationContext
        if (c.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return "Allow Microphone permission for HES before enabling Hey HES wake-word."
        }
        if (!SpeechRecognizer.isRecognitionAvailable(c)) {
            return "On-device speech recognition is unavailable on this phone."
        }
        appCtx = c
        if (!customPhrases.isNullOrEmpty()) {
            phrases = customPhrases.map { it.trim().lowercase(Locale.ROOT) }.filter { it.isNotEmpty() }
        }
        enabled = true
        always = listenAlways
        asleep = false
        paused = false
        consecutiveErrors = 0
        runCatching {
            val svc = Intent(c, HesWakeWordService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) c.startForegroundService(svc) else c.startService(svc)
        }
        main.post { startListeningInternal() }
        return null
    }

    fun stop() {
        enabled = false
        paused = false
        consecutiveErrors = 0
        main.removeCallbacks(restartTask)
        appCtx?.let { c -> runCatching { c.stopService(Intent(c, HesWakeWordService::class.java)) } }
        main.post { destroyInternal() }
    }

    /** Temporarily suspends wake-word mic capture while Core TTS or active STT mic is running. */
    fun setPaused(pause: Boolean) {
        paused = pause
        main.removeCallbacks(restartTask)
        main.post {
            if (pause) {
                destroyInternal()
            } else if (enabled) {
                main.postDelayed(restartTask, 500)
            }
        }
    }

    private fun destroyInternal() {
        runCatching {
            recognizer?.cancel()
            recognizer?.destroy()
        }
        recognizer = null
    }

    private fun startListeningInternal() {
        val c = appCtx ?: return
        if (!enabled || paused || asleep || HesCoreOrb.talking) return
        destroyInternal()
        runCatching {
            val sr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && SpeechRecognizer.isOnDeviceRecognitionAvailable(c)) {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(c)
            } else {
                SpeechRecognizer.createSpeechRecognizer(c)
            }
            sr.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) { consecutiveErrors = 0 }
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onError(error: Int) {
                    if (!enabled || paused || asleep) return
                    val delay = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH,
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> {
                            consecutiveErrors = 0
                            450L
                        }
                        SpeechRecognizer.ERROR_AUDIO,
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> {
                            // Graceful backoff on system HOTWORD / AudioRecord (-38) preemption.
                            consecutiveErrors = (consecutiveErrors + 1).coerceAtMost(5)
                            (500L * (1L shl consecutiveErrors)).coerceAtMost(8000L)
                        }
                        else -> {
                            consecutiveErrors = (consecutiveErrors + 1).coerceAtMost(4)
                            (1000L * consecutiveErrors).coerceAtMost(5000L)
                        }
                    }
                    main.removeCallbacks(restartTask)
                    main.postDelayed(restartTask, delay)
                }

                override fun onResults(results: Bundle?) {
                    consecutiveErrors = 0
                    handleTexts(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty(), isFinal = true)
                    if (enabled && !paused) {
                        main.removeCallbacks(restartTask)
                        main.postDelayed(restartTask, 400L)
                    }
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    handleTexts(partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty(), isFinal = false)
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1400L)
            }
            recognizer = sr
            sr.startListening(intent)
        }.onFailure {
            if (enabled && !paused) {
                consecutiveErrors = (consecutiveErrors + 1).coerceAtMost(5)
                main.postDelayed(restartTask, (1000L * consecutiveErrors).coerceAtMost(8000L))
            }
        }
    }

    private fun handleTexts(candidates: List<String>, isFinal: Boolean) {
        if (!enabled || paused || candidates.isEmpty()) return
        val now = System.currentTimeMillis()
        if (now - lastTriggerMs < 2400L) return

        for (raw in candidates) {
            val lower = raw.lowercase(Locale.ROOT).trim()
            val hit = phrases.firstOrNull { p -> lower.contains(p) } ?: continue
            val idx = lower.indexOf(hit)
            val after = raw.substring((idx + hit.length).coerceAtMost(raw.length)).trim(' ', ',', '.', ':', '!', '?')
            // On partial results, fire immediately for bare wake phrase; if user is mid-sentence wait for final result.
            if (!isFinal && after.isNotEmpty()) return

            lastTriggerMs = now
            pulseConfirm()
            if (appCtx?.let { HesCoreOrb.heardWake(it, after) } == true) return
            bringToFront()
            // Pause wake listener briefly so Core mic / TTS can take the audio stream cleanly.
            setPaused(true)
            HesChannel.channel?.invokeMethod(
                "wakeWord",
                mapOf("phrase" to hit, "command" to after, "raw" to raw),
            )
            return
        }
    }

    @Suppress("DEPRECATION")
    private fun pulseConfirm() {
        val c = appCtx ?: return
        runCatching {
            val v = c.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 45, 50, 75), -1))
            } else {
                v.vibrate(longArrayOf(0, 45, 50, 75), -1)
            }
        }
    }

    private fun bringToFront() {
        val c = appCtx ?: return
        runCatching {
            val i = c.packageManager.getLaunchIntentForPackage(c.packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            }
            if (i != null) c.startActivity(i)
        }
    }
}
