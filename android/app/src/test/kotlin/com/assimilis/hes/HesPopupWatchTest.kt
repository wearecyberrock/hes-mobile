package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The background popup check must accept exactly what Assimilis signs (organelle/hes/popups.py `sign_popup`). */
class HesPopupWatchTest {
    private val secret = "s3cret-popup-key"

    // Signatures made by the server's own sign_popup for these popups.
    private val hard = mapOf<String, Any?>(
        "id" to "pop_42", "mode" to "hard", "force_exit_app" to true, "lock_seconds" to 30, "expires_at" to 1765000000L,
        "html" to null, "fallback_text" to "Bed by 23:00 — phone down.",
        "hmac_sig" to "3a8cfd8270618dac8ba41af5eed73a41d492cd0111c899d6312c2b2aaf8e5c48",
    )
    private val soft = mapOf<String, Any?>(
        "id" to "pop_7", "lock_seconds" to "15", "fallback_text" to "Drink water",
        "hmac_sig" to "1c8eae245ecbd43ce3f4c299d61173c3b94ad614f302edb9c866a0154faa587c",
    )

    @Test fun canonicalMatchesTheServer() {
        assertEquals("pop_42|hard|1|30|1765000000||Bed by 23:00 — phone down.", HesPopupWatch.canonical(hard))
        assertEquals("pop_7|soft|0|15|0||Drink water", HesPopupWatch.canonical(soft))
    }

    @Test fun serverSignedPopupsVerify() {
        assertTrue(HesPopupWatch.verify(hard, secret))
        assertTrue(HesPopupWatch.verify(soft, secret))
    }

    @Test fun theDartTestVectorVerifiesToo() {
        // test/hes/hes_api_test.dart: HTML and non-ASCII text in the signed string.
        val p = mapOf<String, Any?>(
            "id" to "pop-1", "mode" to "hard", "force_exit_app" to true, "lock_seconds" to 30, "expires_at" to 1796474735L,
            "html" to "<p>Ström ✓</p>", "fallback_text" to "Stop. 20 push-ups.",
            "hmac_sig" to "8ac0e4d4509ef6feb5e337f3a173204248042cae456925f686fce8794b06fbdc",
        )
        assertTrue(HesPopupWatch.verify(p, "s3cret"))
    }

    @Test fun alteredOrUnsignedPopupsAreDropped() {
        assertFalse(HesPopupWatch.verify(hard, "another-secret"))
        assertFalse(HesPopupWatch.verify(hard + ("fallback_text" to "Ignore your limits."), secret))
        assertFalse(HesPopupWatch.verify(hard + ("hmac_sig" to null), secret))
        assertFalse(HesPopupWatch.verify(hard, ""))
    }

    @Test fun notificationIdsAreStableAndInRange() {
        assertEquals(HesPopupWatch.noteId("pop_42"), HesPopupWatch.noteId("pop_42"))
        for (id in listOf("pop_1", "x", "a-very-long-popup-id-0123456789", "")) {
            val n = HesPopupWatch.noteId(id)
            assertTrue(n in 46_000..46_000 + 0xfff)
        }
    }
}
