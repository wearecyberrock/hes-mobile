package com.assimilis.hes

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.util.Base64
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.io.File

/**
 * Offline on-device OCR powered by Google ML Kit Text Recognition (runs locally in ~80ms, zero network/tokens).
 * Reads text and bounding blocks from any image file path, content URI, or live Accessibility screenshot.
 */
object HesOcr {
    private val recognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    fun ocrFile(ctx: Context, path: String, callback: (Map<String, Any?>) -> Unit) {
        val f = File(path)
        if (!f.exists() || !f.canRead()) {
            callback(mapOf("ok" to false, "error" to "Image file not found: $path", "text" to ""))
            return
        }
        try {
            val image = InputImage.fromFilePath(ctx, Uri.fromFile(f))
            processImage(image, callback)
        } catch (e: Throwable) {
            callback(mapOf("ok" to false, "error" to (e.message ?: e.toString()), "text" to ""))
        }
    }

    fun ocrBase64(b64: String, callback: (Map<String, Any?>) -> Unit) {
        try {
            val bytes = Base64.decode(b64, Base64.DEFAULT)
            val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            if (bmp == null) {
                callback(mapOf("ok" to false, "error" to "Could not decode screenshot bitmap", "text" to ""))
                return
            }
            val image = InputImage.fromBitmap(bmp, 0)
            processImage(image) { res ->
                runCatching { bmp.recycle() }
                callback(res)
            }
        } catch (e: Throwable) {
            callback(mapOf("ok" to false, "error" to (e.message ?: e.toString()), "text" to ""))
        }
    }

    /** Captures the live screen via AccessibilityService (Android 11+) and runs on-device OCR. */
    fun ocrScreen(callback: (Map<String, Any?>) -> Unit) {
        val svc = AgentAccessibilityService.instance
        if (svc == null) {
            callback(mapOf("ok" to false, "error" to "HES Phone Control (Accessibility) is not enabled", "text" to ""))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            callback(mapOf("ok" to false, "error" to "Live screen OCR requires Android 11 or newer", "text" to ""))
            return
        }
        svc.takeScreenshot { b64 ->
            if (b64.isNullOrEmpty()) {
                callback(mapOf("ok" to false, "error" to "Screen capture failed", "text" to ""))
            } else {
                ocrBase64(b64, callback)
            }
        }
    }

    private fun processImage(image: InputImage, callback: (Map<String, Any?>) -> Unit) {
        recognizer.process(image)
            .addOnSuccessListener { visionText ->
                val blocks = visionText.textBlocks.map { b ->
                    val box = b.boundingBox
                    mapOf(
                        "text" to b.text,
                        "left" to (box?.left ?: 0),
                        "top" to (box?.top ?: 0),
                        "right" to (box?.right ?: 0),
                        "bottom" to (box?.bottom ?: 0),
                    )
                }
                callback(
                    mapOf(
                        "ok" to true,
                        "text" to visionText.text,
                        "blocks" to blocks,
                        "width" to image.width,
                        "height" to image.height,
                    )
                )
            }
            .addOnFailureListener { e ->
                callback(mapOf("ok" to false, "error" to (e.message ?: e.toString()), "text" to ""))
            }
    }
}
