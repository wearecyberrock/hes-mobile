package com.assimilis.hes

import android.content.Context
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File

/**
 * Media for messages and posts: voice notes and files handed to another app.
 *
 * WhatsApp plays a voice note when it is Ogg/Opus. Fish Audio gives raw 16-bit PCM (24 kHz, mono) and Android's
 * own Opus encoder ([MediaCodec], Android 10+) with the Ogg muxer ([MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG])
 * turns it into one, so no codec library ships in the APK.
 */
object HesMedia {

    /** Encodes [pcmPath] (s16le mono at [sampleRate]) to Ogg/Opus at [outPath]. Returns null, or what went wrong. */
    fun pcmToOggOpus(pcmPath: String, sampleRate: Int, outPath: String, bitRate: Int = 32000): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return "Voice notes need Android 10 or newer"
        val pcm = File(pcmPath).readBytes()
        if (pcm.size < 3200) return "The voice audio was empty"
        val out = File(outPath)
        out.parentFile?.mkdirs()
        if (out.exists()) out.delete()
        val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sampleRate, 1).apply {
            setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
        }
        val codec = try {
            MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
        } catch (e: Exception) {
            return "This phone has no Opus encoder (${e.message})"
        }
        var muxer: MediaMuxer? = null
        try {
            codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            muxer = MediaMuxer(outPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG)
            val info = MediaCodec.BufferInfo()
            var track = -1
            var started = false
            var pos = 0
            var inputDone = false
            val deadline = System.currentTimeMillis() + 60_000
            while (System.currentTimeMillis() < deadline) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        buf.clear()
                        val n = minOf(buf.remaining(), pcm.size - pos) and 0x7FFFFFFE // whole 16-bit samples
                        val pts = (pos / 2).toLong() * 1_000_000L / sampleRate
                        if (n <= 0) {
                            codec.queueInputBuffer(i, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            buf.put(pcm, pos, n)
                            codec.queueInputBuffer(i, 0, n, pts, 0)
                            pos += n
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    track = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                    started = true
                } else if (o >= 0) {
                    val data = codec.getOutputBuffer(o)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && started) {
                        data.position(info.offset)
                        data.limit(info.offset + info.size)
                        muxer.writeSampleData(track, data, info)
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            if (!started) return "The Opus encoder produced nothing"
            return null
        } catch (e: Exception) {
            return "Encoding the voice note failed (${e.message})"
        } finally {
            runCatching { codec.stop() }
            runCatching { codec.release() }
            runCatching { muxer?.stop() }
            runCatching { muxer?.release() }
        }
    }

    /**
     * Hands [path] to [pkg] (or the share sheet when empty) as [mime]. For WhatsApp, [jid] (`<digits>@s.whatsapp.net`)
     * opens that chat directly with the file attached; [text] becomes the caption.
     *
     * Any file outside `cacheDir/hes_media` (e.g. gallery `/storage/emulated/0/...` or picker `scaled_*.png`) is staged
     * into `cacheDir/hes_media` first so [FileProvider] always finds a valid configured root.
     */
    fun share(ctx: Context, path: String, mime: String, pkg: String?, jid: String?, text: String?): String? {
        val src = File(path)
        if (!src.exists()) return "The file is gone ($path)"
        val mediaDir = File(ctx.cacheDir, "hes_media").apply { mkdirs() }
        // Prune staged files older than 24h so cache stays lean.
        val cutoff = System.currentTimeMillis() - 24L * 3600_000L
        runCatching {
            mediaDir.listFiles()?.forEach { f ->
                if (f.isFile && f.lastModified() < cutoff && f.canonicalPath != src.canonicalPath) {
                    runCatching { f.delete() }
                }
            }
        }
        val staged: File = try {
            val mediaRoot = mediaDir.canonicalPath
            val srcCanon = src.canonicalPath
            if (srcCanon.startsWith("$mediaRoot${File.separator}") || srcCanon == mediaRoot) {
                src
            } else {
                val safeName = src.name.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "media" }
                val dst = File(mediaDir, "${System.currentTimeMillis()}_$safeName")
                src.copyTo(dst, overwrite = true)
                dst
            }
        } catch (e: Exception) {
            return "HES could not stage that file for sharing (${e.message})"
        }
        val uri = try {
            FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", staged)
        } catch (e: Exception) {
            return "HES cannot share that file (${e.message})"
        }
        val send = Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            if (!text.isNullOrBlank()) putExtra(Intent.EXTRA_TEXT, text)
            if (!jid.isNullOrBlank()) putExtra("jid", jid)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val intent = if (pkg.isNullOrBlank()) Intent.createChooser(send, "Share") else send.setPackage(pkg)
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            ctx.startActivity(intent)
            null
        } catch (e: Exception) {
            "That app did not open (${e.message})"
        }
    }
}
