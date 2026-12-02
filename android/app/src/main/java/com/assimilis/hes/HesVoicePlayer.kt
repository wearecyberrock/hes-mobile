package com.assimilis.hes

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.speech.tts.TextToSpeech
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.Locale

class HesVoicePlayer(private val context: Context) {
    private var mediaPlayer: MediaPlayer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingOfflineText: String? = null

    init {
        try {
            tts = TextToSpeech(context.applicationContext) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    ttsReady = true
                    tts?.language = Locale.UK
                    tts?.setSpeechRate(0.95f)
                    tts?.setPitch(0.92f)
                    pendingOfflineText?.let { say ->
                        pendingOfflineText = null
                        speakOffline(say)
                    }
                }
            }
        } catch (_: Exception) {
        }
    }

    fun playVoiceResponse(voiceObj: JSONObject?, fallbackText: String) {
        val b64 = voiceObj?.optString("audio_b64", "") ?: ""
        if (b64.isNotBlank() && playMp3Base64(b64)) return
        if (fallbackText.isNotBlank()) speakOffline(fallbackText)
    }

    fun playMp3Base64(b64: String): Boolean {
        return try {
            val bytes = Base64.decode(b64, Base64.DEFAULT)
            if (bytes.size < 256) return false
            stopPlayback()
            val outFile = File(context.cacheDir, "hes_voice_${System.currentTimeMillis()}.mp3")
            FileOutputStream(outFile).use { it.write(bytes) }
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                setDataSource(outFile.absolutePath)
                setOnCompletionListener {
                    try { it.release() } catch (_: Exception) {}
                    try { outFile.delete() } catch (_: Exception) {}
                }
                setOnErrorListener { player, _, _ ->
                    try { player.release() } catch (_: Exception) {}
                    try { outFile.delete() } catch (_: Exception) {}
                    true
                }
                prepare()
                start()
            }
            mediaPlayer = mp
            true
        } catch (_: Exception) {
            false
        }
    }

    fun speakOffline(text: String) {
        val clean = text.trim().take(500)
        if (clean.isBlank()) return
        if (!ttsReady) {
            pendingOfflineText = clean
            return
        }
        try {
            tts?.speak(clean, TextToSpeech.QUEUE_FLUSH, null, "hes-tts-${System.currentTimeMillis()}")
        } catch (_: Exception) {
        }
    }

    fun stopPlayback() {
        mediaPlayer?.let { mp ->
            try { if (mp.isPlaying) mp.stop() } catch (_: Exception) {}
            try { mp.release() } catch (_: Exception) {}
        }
        mediaPlayer = null
    }

    fun shutdown() {
        stopPlayback()
        try { tts?.stop(); tts?.shutdown() } catch (_: Exception) {}
        tts = null
    }
}
