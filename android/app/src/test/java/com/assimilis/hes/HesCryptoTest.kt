package com.assimilis.hes

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HesCryptoTest {
    @Test
    fun verifyPopupMatchesCanonicalHmacAndRejectsTampering() {
        val secret = "test-hmac-secret-12345"
        val popup = JSONObject().apply {
            put("id", "pop-123")
            put("mode", "hard")
            put("force_exit_app", true)
            put("lock_seconds", 30)
            put("expires_at", 1800000000L)
            put("html", "<html><body>Lock in</body></html>")
            put("fallback_text", "Lock in")
        }
        val sig = HesCrypto.signPopup(popup, secret)
        popup.put("hmac_sig", sig)
        assertTrue(HesCrypto.verifyPopup(popup, secret))

        val tampered = JSONObject(popup.toString()).apply {
            put("html", "<html><body>Tampered</body></html>")
        }
        assertFalse(HesCrypto.verifyPopup(tampered, secret))
    }

    @Test
    fun excludesPasswordManagersAndBankLoginScreens() {
        assertTrue(HesCrypto.isSensitiveAppOrScreen("com.x8bit.bitwarden", "Vault"))
        assertTrue(HesCrypto.isSensitiveAppOrScreen("com.android.chrome", "NCB Bank Login - Enter PIN"))
        assertFalse(HesCrypto.isSensitiveAppOrScreen("com.android.chrome", "https://github.com/wearecyberrock"))
    }

    @Test
    fun offlineReflexRulesMatchBlockedDomainsAndBedtime() {
        val rules = JSONArray("""[
          {"id":"r1","name":"Clean Guard","kind":"domain_watch","enabled":true,"mode":"hard","force_exit_app":true,"lock_seconds":30,"patterns":["pornhub","xvideos"]},
          {"id":"r2","name":"Bedtime","kind":"bedtime","enabled":true,"mode":"soft","start_hhmm":"23:30","end_hhmm":"05:30"}
        ]""")
        val hit = HesCrypto.matchRules("com.android.chrome", "https://xvideos.com/video", rules, 14, 0)
        assertNotNull(hit)
        assertEquals("r1", hit!!.ruleId)
        assertEquals("hard", hit.mode)

        val bedHit = HesCrypto.matchRules("com.zhiliaoapp.musically", "", rules, 23, 45)
        assertNotNull(bedHit)
        assertEquals("r2", bedHit!!.ruleId)

        // Password managers never trigger rules
        assertNull(HesCrypto.matchRules("com.x8bit.bitwarden", "xvideos", rules, 14, 0))
    }
}
