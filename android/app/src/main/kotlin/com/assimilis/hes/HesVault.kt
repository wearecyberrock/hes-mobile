package com.assimilis.hes

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.util.AtomicFile
import android.view.WindowManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * THE VAULT: passwords, cards and codes. The rules:
 *  - The file is encrypted with a key that lives in the phone's security chip and only works for 45 seconds after the
 *    owner's own fingerprint or PIN. HES cannot open it alone.
 *  - Values never go to the AI, the chat, the state file, a sync or a backup. The AI knows names and field names only
 *    ("Visa: number, expiry") and may ask to fill one; the owner sees which app or website gets it, and unlocks.
 *  - What was filled is hidden from every screen reading, and screenshots are off for a while.
 *  - With a card filled in, HES can not press Pay. Only the owner can.
 */
object HesVault {
    private const val ALIAS = "hes_vault_v1"
    private const val FILE = "hes_vault.bin"
    private const val PREFS = "hes_vault_names"
    private const val OPEN_S = 45
    private const val HOT_MS = 10 * 60_000L

    @Volatile internal var waiting: ((String?) -> Unit)? = null
    private val filled = LinkedHashSet<String>()
    @Volatile private var hotUntil = 0L
    @Volatile private var cardUntil = 0L

    private fun names(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun file(c: Context) = AtomicFile(File(c.noBackupFilesDir, FILE)) // Android never backs this folder up
    fun lockSet(c: Context) = (c.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isDeviceSecure

    /** Names and field names only. */
    fun state(c: Context): Map<String, Any?> = mapOf("lock" to lockSet(c), "items" to (names(c).getString("items", "[]") ?: "[]"))

    // ── Crypto ──

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val b = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= 30) b.setUserAuthenticationParameters(OPEN_S, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
        else @Suppress("DEPRECATION") b.setUserAuthenticationValidityDurationSeconds(OPEN_S)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply { init(b.build()) }.generateKey()
    }

    private fun load(c: Context): JSONObject {
        val f = file(c)
        if (!f.baseFile.exists()) {
            Cipher.getInstance("AES/GCM/NoPadding").init(Cipher.ENCRYPT_MODE, key()) // asks for the unlock all the same
            return JSONObject()
        }
        val b = f.readFully()
        val n = b[0].toInt()
        val x = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 1, n)) }
        return JSONObject(String(x.doFinal(b, 1 + n, b.size - 1 - n), Charsets.UTF_8))
    }

    private fun store(c: Context, all: JSONObject) {
        val x = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val body = x.doFinal(all.toString().toByteArray(Charsets.UTF_8))
        val f = file(c)
        val out = f.startWrite()
        runCatching { out.write(x.iv.size); out.write(x.iv); out.write(body); f.finishWrite(out) }.onFailure { f.failWrite(out); throw it }
        val list = JSONArray()
        for (id in all.keys()) {
            val o = all.getJSONObject(id)
            list.put(JSONObject().put("id", id).put("name", o.optString("name")).put("kind", o.optString("kind")).put("fields", JSONArray(o.getJSONObject("fields").keys().asSequence().toList())))
        }
        names(c).edit().putString("items", list.toString()).apply()
    }

    /** Runs [work] with the vault open, asking for the fingerprint or PIN first when it is not. [done] gets value or why not. */
    private fun <T> open(c: Context, title: String, sub: String, always: Boolean, work: () -> T, done: (T?, String?) -> Unit) {
        if (!lockSet(c)) return done(null, "Set a screen lock on this phone first. It is the key to the vault.")
        fun attempt(ask: Boolean) {
            try {
                if (ask && always) throw UserNotAuthenticatedException()
                done(work(), null)
            } catch (e: KeyPermanentlyInvalidatedException) {
                done(null, "The screen lock was removed, so Android destroyed the key. The old vault cannot be opened any more. RESET starts a new one.")
            } catch (e: Exception) {
                if (!ask || (e !is UserNotAuthenticatedException && e.cause !is UserNotAuthenticatedException)) return done(null, "The vault did not open: ${e.javaClass.simpleName}")
                if (waiting != null) return done(null, "The vault is already asking.")
                waiting = { no -> if (no == null) attempt(false) else done(null, no) }
                runCatching { c.startActivity(Intent(c, VaultActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION).putExtra("t", title).putExtra("s", sub)) }
                    .onFailure { waiting = null; done(null, "The unlock screen did not open.") }
            }
        }
        attempt(true)
    }

    // ── For the Vault page (never for the AI) ──

    fun put(c: Context, item: JSONObject, done: (String?) -> Unit) = open(c, "Save to the vault", item.optString("name"), false, {
        val all = load(c)
        val id = item.optString("id").ifEmpty { "v" + System.currentTimeMillis() }
        val old = all.optJSONObject(id)
        all.put(id, JSONObject().put("name", item.getString("name")).put("kind", item.optString("kind", "login")).put("fields", item.getJSONObject("fields")).put("sites", old?.optJSONArray("sites") ?: JSONArray()))
        store(c, all)
    }) { _, no -> done(no) }

    fun show(c: Context, id: String, done: (Map<String, String>?, String?) -> Unit) = open(c, "Open the vault", "", true, {
        val f = load(c).optJSONObject(id)?.getJSONObject("fields") ?: JSONObject()
        f.keys().asSequence().associateWith { f.getString(it) }
    }, done)

    fun remove(c: Context, id: String, done: (String?) -> Unit) = open(c, "Delete from the vault", "", true, { store(c, load(c).also { it.remove(id) }) }) { _, no -> done(no) }

    fun reset(c: Context) {
        runCatching { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(ALIAS) }
        file(c).delete()
        names(c).edit().clear().apply()
        forget()
    }

    // ── Filling a form ──

    /**
     * Puts [field] of [id] into the text field at (x, y). The unlock screen names the app or website that gets it, and
     * says when it is the first time there (a fake page looks right but its address does not). Null when done.
     */
    fun fill(c: Context, id: String, field: String, x: Int, y: Int, done: (String?) -> Unit) {
        val svc = AgentAccessibilityService.instance ?: return done("Phone Control is off.")
        val pkg = svc.getCurrentPackage() ?: return done("I cannot tell which app is open.")
        val where = svc.guard?.siteIn(pkg)?.let { WebFilter.hostOf(it) }
        val spot = where ?: pkg
        val app = ScreenNames.label(c, pkg)
        val meta = runCatching { JSONArray(names(c).getString("items", "[]")) }.getOrDefault(JSONArray())
        val it = (0 until meta.length()).map { i -> meta.getJSONObject(i) }.firstOrNull { o -> o.optString("id") == id } ?: return done("Nothing like that is in the vault.")
        if (svc.isWeb(pkg) && where == null) return done("I cannot read this page's address, so I will not put a secret in it. Fill it yourself.")
        val known = spot in (names(c).getString("sites:$id", "") ?: "").split("\n")
        // Within one form the same item goes to the same place without a second unlock, as long as the key is still open.
        val again = System.currentTimeMillis() < hotUntil && lastFill == "$id@$spot"
        open(c, "Fill ${it.optString("name")} into ${where ?: app}?", if (known) "HES types it. You press the last button yourself." else "FIRST TIME HERE. Check that the address is right: ${where ?: pkg}", !again, {
            load(c).optJSONObject(id)?.getJSONObject("fields")?.optString(field).orEmpty()
        }) { v, no ->
            if (no != null) return@open done(no)
            if (v.isNullOrEmpty()) return@open done("\"${it.optString("name")}\" has no $field.")
            // The unlock screen just closed: give the app a moment to be in front again, and check it is the same one.
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                val s = AgentAccessibilityService.instance
                if (s == null || s.getCurrentPackage() != pkg || (where != null && s.guard?.siteIn(pkg)?.let { b -> WebFilter.hostOf(b) } != where)) return@postDelayed done("The screen changed, so I did not fill it.")
                synchronized(filled) { filled.add(v) }
                hotUntil = System.currentTimeMillis() + HOT_MS
                if (it.optString("kind") == "card" || it.optString("kind") == "bank") cardUntil = hotUntil
                lastFill = "$id@$spot"
                if (!s.fillAt(x, y, v)) return@postDelayed done("That is not a field I can type in.")
                if (!known) names(c).edit().putString("sites:$id", ((names(c).getString("sites:$id", "") ?: "") + "\n" + spot).trim()).apply()
                done(null)
            }, if (again) 50 else 700)
        }
    }

    @Volatile private var lastFill = ""

    /** Nothing may take a picture of the screen: a secret is probably on it. */
    fun hot() = System.currentTimeMillis() < hotUntil

    /** A card is filled in: HES must not press this. */
    fun blocksTap(label: String) = System.currentTimeMillis() < cardUntil && VaultRules.pays(label)

    fun mask(t: String): String = if (!hot() || t.isEmpty()) t else synchronized(filled) { VaultRules.mask(t, filled) }

    fun forget() {
        synchronized(filled) { filled.clear() }
        hotUntil = 0; cardUntil = 0; lastFill = ""
    }
}

/** Pure rules, unit-tested. */
object VaultRules {
    private val pay = Regex("""\b(pay|buy|purchase|order|checkout|check out|subscribe|donate|transfer|confirm|submit|continue|complete|place|send|book|proceed|next|done|ok|yes)\b""", RegexOption.IGNORE_CASE)

    /** With a card on the form, any button that could be the last step counts, and so does one without a name. */
    fun pays(label: String) = label.isBlank() || pay.containsMatchIn(label)

    /** Hides every secret, also when the app shows it in groups ("4111 1111 …") or only part of it. */
    fun mask(t: String, secrets: Collection<String>): String {
        val flat = t.filter { it.isLetterOrDigit() }
        for (s in secrets) {
            if (s.length >= 3 && t.contains(s)) return "•••• (filled from the vault)"
            val f = s.filter { it.isLetterOrDigit() }
            if (f.length >= 6 && (flat.contains(f) || (flat.length >= 6 && f.contains(flat)))) return "•••• (filled from the vault)"
        }
        return t
    }
}

/** An empty see-through screen that only shows Android's own fingerprint or PIN prompt. */
class VaultActivity : Activity() {
    private var told = false

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        if (HesVault.waiting == null) return finish()
        val title = intent.getStringExtra("t") ?: "Open the vault"
        val p = BiometricPrompt.Builder(this).setTitle(title).setSubtitle(intent.getStringExtra("s").orEmpty())
        if (Build.VERSION.SDK_INT >= 30) p.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        else if (Build.VERSION.SDK_INT >= 29) @Suppress("DEPRECATION") p.setDeviceCredentialAllowed(true)
        else {
            // Android 9 has no PIN in this prompt: its own lock screen page does it.
            @Suppress("DEPRECATION")
            val i = (getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).createConfirmDeviceCredentialIntent(title, intent.getStringExtra("s"))
            if (i == null) return end("Set a screen lock on this phone first.")
            @Suppress("DEPRECATION")
            return startActivityForResult(i, 1)
        }
        p.build().authenticate(CancellationSignal(), mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) = end(null)
            override fun onAuthenticationError(code: Int, msg: CharSequence?) = end("You did not unlock the vault.")
        })
    }

    @Deprecated("Android 9 only")
    override fun onActivityResult(req: Int, res: Int, data: Intent?) = end(if (res == RESULT_OK) null else "You did not unlock the vault.")

    private fun end(no: String?) {
        if (told) return
        told = true
        val w = HesVault.waiting
        HesVault.waiting = null
        finish()
        w?.invoke(no)
    }

    override fun onDestroy() {
        if (isFinishing) end("You did not unlock the vault.")
        super.onDestroy()
    }
}
