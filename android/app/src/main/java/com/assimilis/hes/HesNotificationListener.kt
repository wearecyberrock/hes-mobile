package com.assimilis.hes

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject

/**
 * Captures bank & payment transaction notifications directly on Android so HES automatically
 * logs real spending even when Gmail or WhatsApp are unavailable. Strictly ignores OTP/2FA codes.
 */
class HesNotificationListener : NotificationListenerService() {
    private lateinit var prefs: HesPrefs

    companion object {
        private val BANK_HINTS = listOf(
            "ncb", "scotia", "sagicor", "jn bank", "cibc", "chase", "bank", "visa", "mastercard",
            "paypal", "cash app", "wise", "revolut", "monzo", "wallet", "card", "debit", "credit", "lynk"
        )
        private val OTP_REGEX = Regex("""\b(otp|one[- ]time|verification\s+code|security\s+code|login\s+code|2fa)\b""", RegexOption.IGNORE_CASE)
        private val AMOUNT_REGEX = Regex("""(JMD|USD|GBP|EUR|J\$|US\$|\$|£|€)\s*\d|\d\s*(JMD|USD|GBP|EUR)""", RegexOption.IGNORE_CASE)
    }

    override fun onCreate() {
        super.onCreate()
        prefs = HesPrefs(applicationContext)
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val pkg = sbn.packageName ?: return
        if (pkg == applicationContext.packageName) return
        if (HesCrypto.isSensitiveAppOrScreen(pkg, null)) return

        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim()
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim()
            ?: ""
        val combined = "$pkg $title $text"
        val low = combined.lowercase()

        if (OTP_REGEX.containsMatchIn(low)) return
        val looksLikeBank = BANK_HINTS.any { low.contains(it) } && AMOUNT_REGEX.containsMatchIn("$title $text")
        if (!looksLikeBank) return

        prefs.enqueueTelemetry(JSONObject().apply {
            put("kind", "notification")
            put("package", pkg)
            put("app", pkg.substringAfterLast('.'))
            put("title", title.take(120))
            put("text", text.take(260))
            put("is_bank", true)
            put("at", sbn.postTime / 1000.0)
        })
    }
}
