package com.assimilis.hes

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Pure JVM logic for HES V2 Android:
 * - Byte-for-byte HMAC-SHA256 popup signature verification matching organelle/hes/popups.py
 * - On-device sensitive-app & banking login/PIN exclusion
 * - <1s offline reflex rule evaluation (domain watch, app limit, bedtime, keyword watch)
 * - Fast offline fallback System popup HTML generator
 */
object HesCrypto {
    private val SENSITIVE_PACKAGES = setOf(
        "com.x8bit.bitwarden",
        "com.onepassword.android",
        "com.agilebits.onepassword",
        "keepass2android.keepass2android",
        "com.lastpass.lpandroid",
        "com.dashlane",
        "com.google.android.apps.authenticator2",
        "com.authy.authy",
        "com.microsoft.azureauthenticator",
        "com.proton.pass"
    )

    private val SENSITIVE_TITLE_REGEX = Regex(
        """\b(password\s*manager|enter\s+pin|enter\s+passcode|two-?factor|2fa\s+code|otp\s+code|bank\s+login|master\s+password|recovery\s+phrase|seed\s+phrase)\b""",
        RegexOption.IGNORE_CASE
    )

    fun isSensitiveAppOrScreen(pkg: String?, titleOrUrl: String?): Boolean {
        val p = (pkg ?: "").lowercase().trim()
        if (p.isNotEmpty() && SENSITIVE_PACKAGES.any { p.contains(it) }) return true
        val t = titleOrUrl ?: ""
        if (t.isNotEmpty() && SENSITIVE_TITLE_REGEX.containsMatchIn(t)) return true
        return false
    }

    fun canonicalPopupString(popup: JSONObject): String {
        val id = popup.optString("id", "")
        val mode = popup.optString("mode", "soft")
        val forceExit = if (popup.optBoolean("force_exit_app", false)) "1" else "0"
        val lockSec = popup.optInt("lock_seconds", 0).toString()
        val expiresAt = popup.optLong("expires_at", 0L).toString()
        val html = popup.optString("html", "")
        val fallback = popup.optString("fallback_text", "")
        return "$id|$mode|$forceExit|$lockSec|$expiresAt|$html|$fallback"
    }

    fun signPopup(popup: JSONObject, hmacSecret: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(hmacSecret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        val digest = mac.doFinal(canonicalPopupString(popup).toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    fun verifyPopup(popup: JSONObject, hmacSecret: String): Boolean {
        val sig = popup.optString("hmac_sig", "")
        if (sig.isBlank() || hmacSecret.isBlank()) return false
        val expected = signPopup(popup, hmacSecret)
        return MessageDigest.isEqual(expected.toByteArray(Charsets.UTF_8), sig.toByteArray(Charsets.UTF_8))
    }

    data class RuleHit(
        val ruleId: String,
        val name: String,
        val mode: String,
        val forceExitApp: Boolean,
        val lockSeconds: Int,
        val cooldownSec: Int,
        val message: String,
        val questTitle: String,
        val matched: String
    )

    fun inBedtimeWindow(startHhmm: String, endHhmm: String, hour24: Int, minute: Int): Boolean {
        val parse = { s: String ->
            val parts = s.split(":")
            if (parts.size == 2) {
                val h = parts[0].toIntOrNull()
                val m = parts[1].toIntOrNull()
                if (h != null && m != null) h * 60 + m else -1
            } else -1
        }
        val start = parse(startHhmm)
        val end = parse(endHhmm)
        if (start < 0 || end < 0) return false
        val cur = hour24 * 60 + minute
        return if (start <= end) cur in start..end else (cur >= start || cur <= end)
    }

    fun matchRules(
        pkg: String,
        domainOrUrl: String,
        rules: JSONArray,
        hour24: Int,
        minute: Int
    ): RuleHit? {
        if (isSensitiveAppOrScreen(pkg, domainOrUrl)) return null
        val blob = "$pkg $domainOrUrl".lowercase()
        for (i in 0 until rules.length()) {
            val r = rules.optJSONObject(i) ?: continue
            if (!r.optBoolean("enabled", true)) continue
            val kind = r.optString("kind", "domain_watch").lowercase()
            val mode = r.optString("mode", "soft").lowercase()
            if (kind == "bedtime") {
                val start = r.optString("start_hhmm", "")
                val end = r.optString("end_hhmm", "")
                if (start.isNotBlank() && end.isNotBlank() && inBedtimeWindow(start, end, hour24, minute)) {
                    return RuleHit(
                        ruleId = r.optString("id", "bedtime"),
                        name = r.optString("name", "Bedtime Guard"),
                        mode = mode,
                        forceExitApp = r.optBoolean("force_exit_app", mode == "hard"),
                        lockSeconds = r.optInt("lock_seconds", 0),
                        cooldownSec = r.optInt("cooldown_sec", 1800),
                        message = r.optString("message", "Past bedtime. Put the phone down."),
                        questTitle = r.optString("quest_title", "Lights out now"),
                        matched = "bedtime ($start-$end)"
                    )
                }
                continue
            }
            val patterns = r.optJSONArray("patterns") ?: continue
            for (j in 0 until patterns.length()) {
                val p = patterns.optString(j, "").lowercase().trim()
                if (p.isNotEmpty() && blob.contains(p)) {
                    return RuleHit(
                        ruleId = r.optString("id", "rule"),
                        name = r.optString("name", "HES Guard"),
                        mode = mode,
                        forceExitApp = r.optBoolean("force_exit_app", mode == "hard"),
                        lockSeconds = r.optInt("lock_seconds", if (mode == "hard") 20 else 0),
                        cooldownSec = r.optInt("cooldown_sec", 300),
                        message = r.optString("message", "Reset your focus immediately."),
                        questTitle = r.optString("quest_title", "Emergency Reset: 20 push-ups"),
                        matched = p
                    )
                }
            }
        }
        return null
    }

    fun buildOfflineReflexHtml(hit: RuleHit): String {
        val esc = { s: String ->
            s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        }
        val title = esc(hit.name)
        val msg = esc("${hit.message} (Caught: ${hit.matched})")
        val quest = esc(hit.questTitle)
        val isHard = hit.mode == "hard"
        val lock = hit.lockSeconds.coerceIn(0, 300)
        return """<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{min-height:100vh;display:flex;align-items:center;justify-content:center;padding:20px;background:rgba(3,6,13,.90);font-family:sans-serif;color:#eef8ff}
.card{width:100%;max-width:440px;border-radius:18px;padding:22px;background:linear-gradient(180deg,#0d1b36,#050a16);border:1.5px solid #38d6ff;box-shadow:0 0 36px rgba(56,214,255,.32)}
.badge{font-size:11px;letter-spacing:.18em;color:#38d6ff;font-weight:700;margin-bottom:10px}
h1{font-size:22px;margin-bottom:10px}
p{font-size:15px;line-height:1.5;color:#cfe2f5;margin-bottom:14px}
.jbox{display:none;padding:10px;border-radius:10px;background:rgba(56,214,255,.10);border:1px solid rgba(56,214,255,.35);margin-bottom:12px;font-size:13.5px}
.trow{display:flex;gap:6px;margin-bottom:8px}
.trow input{flex:1;padding:10px;border-radius:10px;border:1px solid rgba(255,255,255,.2);background:rgba(0,0,0,.35);color:#eef8ff}
.timer{font-family:monospace;color:#ffc857;font-size:13px;margin-bottom:12px}
.btn{width:100%;padding:12px;border-radius:10px;border:1px solid rgba(255,255,255,.18);background:rgba(255,255,255,.07);color:#eef8ff;font-size:14px;font-weight:700;margin-top:8px}
.btn.primary{background:#38d6ff;color:#03060d;border-color:#38d6ff}
.btn.jarvis{border-color:#38d6ff;color:#38d6ff;background:rgba(56,214,255,.10)}
.btn.danger{border-color:#ff5d73;color:#ff9fb0}
.btn:disabled{opacity:.45}
</style></head><body><div class="card">
<div class="badge" id="badge">HES // INSTANT REFLEX GUARD</div>
<h1 id="ptitle">$title</h1>
<p id="pmsg">$msg</p>
<div id="jbox" class="jbox"></div>
<div id="timer" class="timer"></div>
<div class="trow"><input id="tin" placeholder="Reply to JARVIS..."><button class="btn jarvis" style="width:auto;margin-top:0" onclick="sendTxt()">Send</button></div>
<button class="btn jarvis" onclick="HES.startVoiceReply()">Talk to JARVIS (Mic)</button>
${if (quest.isNotBlank()) """<button class="btn primary" onclick="HES.sendAction('accept_quest', JSON.stringify({title:'$quest'}))">Accept: $quest</button>""" else ""}
<button class="btn" onclick="HES.sendAction('journal', JSON.stringify({note:'Reflex caught: $title'}))">Log Trigger to Journal</button>
<button id="dismiss" class="btn danger" onclick="HES.dismiss()">Acknowledge &amp; Close</button>
</div>
<script>
let left = $lock;
const isHard = $isHard;
const btn = document.getElementById('dismiss');
const t = document.getElementById('timer');
const jbox = document.getElementById('jbox');
let escapeTaps = 0;
document.getElementById('badge').addEventListener('click', () => {
  escapeTaps++;
  if (escapeTaps >= 5) { left = 0; tick(); }
});
window.__hesJarvisReply = function(reply, heard) {
  jbox.style.display = 'block';
  jbox.textContent = (heard ? ('You: "' + heard + '" · ') : '') + 'JARVIS: ' + String(reply || '');
};
function sendTxt() {
  const inp = document.getElementById('tin');
  const v = (inp.value || '').trim();
  if (!v) return;
  inp.value = '';
  jbox.style.display = 'block';
  jbox.textContent = 'You: "' + v + '" · JARVIS thinking...';
  HES.sendVoiceReply(v);
}
function tick() {
  if (isHard && left > 0) {
    btn.disabled = true;
    btn.textContent = 'Locked (' + left + 's)';
    t.textContent = 'HARD LOCK · Step back & breathe (' + left + 's)';
    left--; setTimeout(tick, 1000);
  } else {
    btn.disabled = false;
    btn.textContent = 'Acknowledge & Close';
    t.textContent = isHard ? 'Lock complete.' : '';
  }
}
tick();
setTimeout(() => { try { HES.speak(document.getElementById('ptitle').textContent + '. ' + document.getElementById('pmsg').textContent); } catch(e) {} }, 250);
</script></body></html>"""
    }
}
