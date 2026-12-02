package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject
import java.util.Calendar
import java.util.concurrent.Executors

/**
 * Watches active foreground apps and browser URL bars across Chrome, Brave, Edge, Firefox,
 * Samsung Internet, and Opera. Strictly excludes password managers and banking login/PIN screens.
 * Evaluates cached HES reflex rules locally in <1s (even offline) and executes GLOBAL_ACTION_HOME
 * in hard mode before launching the live System popup overlay.
 */
class HesAccessibilityService : AccessibilityService() {
    private lateinit var prefs: HesPrefs
    private lateinit var api: HesApiClient
    private val io = Executors.newSingleThreadExecutor()
    private var lastDomainLogged = ""
    private var lastDomainLoggedAt = 0L

    companion object {
        private val BROWSER_URL_IDS = mapOf(
            "com.android.chrome" to "com.android.chrome:id/url_bar",
            "com.brave.browser" to "com.brave.browser:id/url_bar",
            "com.microsoft.emmx" to "com.microsoft.emmx:id/url_bar",
            "org.mozilla.firefox" to "org.mozilla.firefox:id/mozac_browser_toolbar_url_view",
            "com.sec.android.app.sbrowser" to "com.sec.android.app.sbrowser:id/location_bar_edit_text",
            "com.opera.browser" to "com.opera.browser:id/url_field"
        )
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        prefs = HesPrefs(applicationContext)
        api = HesApiClient(prefs)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val pkg = event.packageName?.toString() ?: return
        if (pkg == applicationContext.packageName) return
        if (HesCrypto.isSensitiveAppOrScreen(pkg, null)) return

        val urlText = extractBrowserUrl(pkg)
        if (HesCrypto.isSensitiveAppOrScreen(pkg, urlText)) return

        val nowMs = System.currentTimeMillis()
        if (urlText.isNotBlank() && (urlText != lastDomainLogged || nowMs - lastDomainLoggedAt > 60_000L)) {
            lastDomainLogged = urlText
            lastDomainLoggedAt = nowMs
            val cleanDom = urlText.removePrefix("https://").removePrefix("http://").substringBefore("/").lowercase()
            if (cleanDom.contains(".")) {
                prefs.enqueueTelemetry(JSONObject().apply {
                    put("kind", "browser_url")
                    put("browser", pkg.substringAfterLast('.'))
                    put("domain", cleanDom.take(120))
                    put("url", urlText.substringBefore("?").take(200))
                    put("minutes", 1.0)
                    put("at", nowMs / 1000.0)
                })
            }
        }

        val cal = Calendar.getInstance()
        val hit = HesCrypto.matchRules(
            pkg = pkg,
            domainOrUrl = urlText,
            rules = prefs.getRules(),
            hour24 = cal.get(Calendar.HOUR_OF_DAY),
            minute = cal.get(Calendar.MINUTE)
        ) ?: return

        val lastTrig = prefs.getLastTriggerAt(hit.ruleId)
        if (nowMs - lastTrig < hit.cooldownSec * 1000L) return
        prefs.setLastTriggerAt(hit.ruleId, nowMs)

        // Hard mode: exit the offending app/tab immediately!
        if (hit.forceExitApp || hit.mode == "hard") {
            performGlobalAction(GLOBAL_ACTION_HOME)
        }

        // Launch immediate <1s offline reflex popup right now
        val offlineHtml = HesCrypto.buildOfflineReflexHtml(hit)
        HesOverlayService.showPopup(
            context = applicationContext,
            popupId = "offline-${hit.ruleId}-$nowMs",
            title = hit.name,
            mode = hit.mode,
            lockSeconds = hit.lockSeconds,
            html = offlineHtml,
            verified = true
        )

        // Notify Assimilis asynchronously so it can log the trigger and live-code a richer follow-up popup if online
        if (prefs.isPaired) {
            io.execute {
                val live = api.sendTrigger(hit.ruleId, hit.matched, pkg, urlText)
                if (live != null && live.has("html")) {
                    val secret = prefs.hmacSecret
                    if (secret.isBlank() || HesCrypto.verifyPopup(live, secret)) {
                        val pid = live.optString("id", "")
                        if (pid.isNotBlank()) prefs.markPopupShown(pid)
                        HesOverlayService.showPopup(
                            context = applicationContext,
                            popupId = pid,
                            title = live.optString("title", hit.name),
                            mode = live.optString("mode", hit.mode),
                            lockSeconds = live.optInt("lock_seconds", hit.lockSeconds),
                            html = live.optString("html", offlineHtml),
                            verified = true
                        )
                    }
                }
            }
        }
    }

    private fun extractBrowserUrl(pkg: String): String {
        val viewId = BROWSER_URL_IDS[pkg] ?: return ""
        val root: AccessibilityNodeInfo = rootInActiveWindow ?: return ""
        return try {
            val nodes = root.findAccessibilityNodeInfosByViewId(viewId)
            val txt = nodes?.firstOrNull()?.text?.toString()?.trim() ?: ""
            txt.take(200)
        } catch (_: Exception) {
            ""
        }
    }

    override fun onInterrupt() {}
}
