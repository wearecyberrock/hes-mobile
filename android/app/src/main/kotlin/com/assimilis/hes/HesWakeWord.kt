package com.assimilis.hes

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.util.Locale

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
    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var appCtx: Context? = null

    @Volatile var enabled = false
        private set
    @Volatile var paused = false
        private set
    @Volatile private var phrases: List<String> = listOf("hey hes", "ok hes", "hey hess", "hey system", "arise")
    @Volatile private var lastTriggerMs = 0L

    private val restartTask = Runnable {
        if (enabled && !paused) startListeningInternal()
    }

    fun start(ctx: Context, customPhrases: List<String>? = null): String? {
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
        paused = false
        main.post { startListeningInternal() }
        return null
    }

    fun stop() {
        enabled = false
        paused = false
        main.removeCallbacks(restartTask)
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
                main.postDelayed(restartTask, 450)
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
        if (!enabled || paused) return
        destroyInternal()
        runCatching {
            val sr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && SpeechRecognizer.isOnDeviceRecognitionAvailable(c)) {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(c)
            } else {
                SpeechRecognizer.createSpeechRecognizer(c)
            }
            sr.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onError(error: Int) {
                    if (!enabled || paused) return
                    val delay = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH,
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> 350L
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> 900L
                        else -> 1500L
                    }
                    main.removeCallbacks(restartTask)
                    main.postDelayed(restartTask, delay)
                }

                override fun onResults(results: Bundle?) {
                    handleTexts(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty(), isFinal = true)
                    if (enabled && !paused) {
                        main.removeCallbacks(restartTask)
                        main.postDelayed(restartTask, 350L)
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
                main.postDelayed(restartTask, 2500L)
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
