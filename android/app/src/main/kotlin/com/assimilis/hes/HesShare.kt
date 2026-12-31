package com.assimilis.hes

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.Closeable
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.UUID
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * One encrypted line between two phones, over any pair of streams (Bluetooth or Wi-Fi). Nothing here needs Android, so
 * it is tested on the JVM.
 *
 * Each side makes a one-time key. The sender first sends only a fingerprint of its key, and shows the key after it has
 * seen the receiver's: someone in the middle cannot try keys until the six digits match. Both screens show [code]; when
 * the people see the same one, nobody sits in between. Every frame is AES-GCM with a counter, so a changed, missing or
 * repeated frame ends the line.
 */
class ShareWire(input: InputStream, output: OutputStream, private val sender: Boolean) {
    private val din = DataInputStream(input.buffered(1 shl 16))
    private val dout = DataOutputStream(output.buffered(1 shl 16))
    private lateinit var mine: SecretKeySpec
    private lateinit var theirs: SecretKeySpec
    private var sent = 0L
    private var got = 0L
    var code = ""
        private set

    fun handshake() {
        val pair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        val pub = pair.public.encoded
        val nonce: ByteArray
        val other: ByteArray
        dout.writeInt(MAGIC)
        if (sender) {
            nonce = ByteArray(32).also { SecureRandom().nextBytes(it) }
            put(sha(pub, nonce))
            hello()
            other = take(300)
            put(pub)
            put(nonce)
        } else {
            hello()
            val promised = take(32)
            put(pub)
            other = take(300)
            nonce = take(32)
            if (!MessageDigest.isEqual(promised, sha(other, nonce))) throw IOException("The other phone changed its key. Stop here and try again.")
        }
        val theirKey = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(other))
        val secret = KeyAgreement.getInstance("ECDH").run { init(pair.private); doPhase(theirKey, true); generateSecret() }
        val a = if (sender) pub else other
        val b = if (sender) other else pub
        val root = hmac(sha(a, b, nonce), secret)
        val down = SecretKeySpec(hmac(root, "hes share: sender".toByteArray()), "AES")
        val up = SecretKeySpec(hmac(root, "hes share: receiver".toByteArray()), "AES")
        mine = if (sender) down else up
        theirs = if (sender) up else down
        val n = ByteBuffer.wrap(sha("hes share: code".toByteArray(), a, b, nonce)).int.toLong() and 0xffffffffL
        code = (n % 1_000_000).toString().padStart(6, '0')
    }

    private fun hello() {
        dout.flush()
        if (din.readInt() != MAGIC) throw IOException("That is not HES, or an older one. Update both.")
    }

    fun send(type: Char, data: ByteArray = ByteArray(0), length: Int = data.size) {
        val c = cipher(Cipher.ENCRYPT_MODE, mine, sent++)
        c.updateAAD(byteArrayOf(type.code.toByte()))
        val out = c.doFinal(data, 0, length)
        dout.writeByte(type.code)
        dout.writeInt(out.size)
        dout.write(out)
        dout.flush()
    }

    fun read(): Pair<Char, ByteArray> {
        val type = din.readByte()
        val n = din.readInt()
        if (n < 16 || n > MAX) throw IOException("The other phone sent something I do not understand.")
        val c = cipher(Cipher.DECRYPT_MODE, theirs, got++)
        c.updateAAD(byteArrayOf(type))
        return type.toInt().toChar() to c.doFinal(ByteArray(n).also { din.readFully(it) })
    }

    private fun cipher(mode: Int, key: SecretKeySpec, n: Long) = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(mode, key, GCMParameterSpec(128, ByteBuffer.allocate(12).putInt(0).putLong(n).array()))
    }

    private fun put(b: ByteArray) {
        dout.writeShort(b.size)
        dout.write(b)
        dout.flush()
    }

    private fun take(max: Int): ByteArray {
        val n = din.readUnsignedShort()
        if (n == 0 || n > max) throw IOException("That is not HES, or an older one. Update both.")
        return ByteArray(n).also { din.readFully(it) }
    }

    companion object {
        const val MAGIC = 0x48455332 // HES2
        const val CHUNK = 48 * 1024
        const val MAX = 512 * 1024
        fun sha(vararg p: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").run {
            for (x in p) {
                update(ByteBuffer.allocate(4).putInt(x.size).array())
                update(x)
            }
            digest()
        }
        private fun hmac(key: ByteArray, data: ByteArray): ByteArray = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }

        /** A name that can only ever be a file inside the folder it is put in. */
        fun safeName(n: String): String = n.substringAfterLast('/').substringAfterLast('\\').replace(Regex("[\\x00-\\x1f<>:\"|?*]"), "_").trim().trimStart('.').takeLast(120).ifEmpty { "file" }
    }
}

/** What goes over the line once both people said the codes match. */
object ShareFlow {
    /** [say] gets (event, text); [agree] waits for this phone's person. Returns when everything arrived. */
    fun give(w: ShareWire, manifest: String, files: List<File>, say: (String, String) -> Unit, agree: () -> Boolean) {
        w.handshake()
        say("code", w.code)
        if (!agree()) { w.send('N'); throw IOException("Stopped: the codes did not match.") }
        w.send('M', manifest.toByteArray())
        when (w.read().first) {
            'Y' -> {}
            else -> throw IOException("They said no.")
        }
        val total = files.sumOf { it.length() }.coerceAtLeast(1)
        var done = 0L
        var told = -1L
        val buf = ByteArray(ShareWire.CHUNK)
        for (f in files) {
            val md = MessageDigest.getInstance("SHA-256")
            w.send('F', ByteBuffer.allocate(8).putLong(f.length()).array())
            f.inputStream().use { i ->
                while (true) {
                    val n = i.read(buf)
                    if (n < 0) break
                    md.update(buf, 0, n)
                    w.send('D', buf, n)
                    done += n
                    val p = done * 100 / total
                    if (p != told) { told = p; say("progress", "$p") }
                }
            }
            w.send('E', md.digest())
        }
        w.send('Z')
        if (w.read().first != 'K') throw IOException("They did not get all of it.")
        say("done", manifest)
    }

    fun take(w: ShareWire, folder: File, names: (String) -> List<String>, say: (String, String) -> Unit, agree: () -> Boolean): List<File> {
        w.handshake()
        say("code", w.code)
        val (t, m) = w.read()
        if (t != 'M') throw IOException("They stopped: the codes did not match.")
        val manifest = m.decodeToString()
        say("offer", manifest)
        if (!agree()) { w.send('N'); throw IOException("Not taken.") }
        w.send('Y')
        folder.mkdirs()
        val want = names(manifest)
        val out = ArrayList<File>()
        try {
            while (true) {
                val (type, head) = w.read()
                if (type == 'Z') break
                if (type != 'F' || out.size >= want.size) throw IOException("They sent more than they said.")
                val size = ByteBuffer.wrap(head).long
                if (size < 0 || size > folder.usableSpace - 50_000_000L) throw IOException("There is not enough room on this phone.")
                val f = File(folder, "${out.size}_${ShareWire.safeName(want[out.size])}").also { out.add(it) }
                val md = MessageDigest.getInstance("SHA-256")
                var got = 0L
                var told = -1L
                f.outputStream().use { o ->
                    while (true) {
                        val (k, d) = w.read()
                        if (k == 'E') {
                            if (got != size || !MessageDigest.isEqual(d, md.digest())) throw IOException("A file was damaged on the way.")
                            break
                        }
                        got += d.size
                        if (k != 'D' || got > size) throw IOException("They sent more than they said.")
                        md.update(d)
                        o.write(d)
                        val p = got * 100 / size.coerceAtLeast(1)
                        if (p != told) { told = p; say("progress", "$p") }
                    }
                }
            }
            if (out.size != want.size) throw IOException("Not everything came.")
        } catch (e: Exception) {
            out.forEach { it.delete() }
            throw e
        }
        w.send('K')
        return out
    }
}

/**
 * Sharing with another HES close by: Bluetooth, or Wi-Fi when both are on the same one (much faster). Only while the
 * SHARE page is open; one transfer at a time. Dart decides what may be shared (tools/nearby.dart).
 */
@SuppressLint("MissingPermission")
object HesShare {
    private val BT: UUID = UUID.fromString("6d2f9a51-1c1e-4b7a-9d63-3a0c5be1f7d4")
    private const val NSD = "_hesshare._tcp."
    private val main = Handler(Looper.getMainLooper())
    private val answer = SynchronousQueue<Boolean>()
    private val open = java.util.concurrent.CopyOnWriteArrayList<Closeable>()
    @Volatile private var busy = false
    @Volatile private var run = 0

    private fun emit(event: String, vararg p: Pair<String, Any?>) = main.post {
        runCatching { HesChannel.channel?.invokeMethod("shareEvent", mapOf("event" to event, *p)) }
    }

    private fun adapter(c: Context): BluetoothAdapter? = (c.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter?.takeIf { runCatching { it.isEnabled }.getOrDefault(false) }

    /** The person's yes or no to the codes (sender) or to what is offered (receiver). */
    fun reply(yes: Boolean) = Thread { runCatching { answer.offer(yes, 5, TimeUnit.SECONDS) } }.start()

    private fun wait() = answer.poll(3, TimeUnit.MINUTES) ?: false

    fun stop() {
        run++
        busy = false
        for (x in open) runCatching { x.close() }
        open.clear()
    }

    /** Waits for one phone to connect. [name] is what the others see. */
    fun receive(c: Context, name: String): String {
        stop()
        val mine = run
        val tag = "HES ${name.take(24)}"
        val tcp = runCatching { ServerSocket(0) }.getOrNull()
        val ad = adapter(c)
        val bt = runCatching { ad?.listenUsingInsecureRfcommWithServiceRecord("HES share", BT) }.getOrNull()
        if (tcp == null && bt == null) return JSONObject().put("ok", false).put("error", "Turn on Bluetooth or Wi-Fi first.").toString()
        if (tcp != null) {
            open.add(tcp)
            runCatching {
                val nm = c.getSystemService(Context.NSD_SERVICE) as NsdManager
                val l = object : NsdManager.RegistrationListener {
                    override fun onServiceRegistered(i: NsdServiceInfo) {}
                    override fun onRegistrationFailed(i: NsdServiceInfo, e: Int) {}
                    override fun onServiceUnregistered(i: NsdServiceInfo) {}
                    override fun onUnregistrationFailed(i: NsdServiceInfo, e: Int) {}
                }
                nm.registerService(NsdServiceInfo().apply { serviceName = tag; serviceType = NSD; port = tcp.localPort }, NsdManager.PROTOCOL_DNS_SD, l)
                open.add(Closeable { nm.unregisterService(l) })
            }
            Thread { runCatching { while (run == mine) tcp.accept().let { s -> s.soTimeout = 200_000; taking(c, mine, s.getInputStream(), s.getOutputStream(), s) } } }.start()
        }
        if (bt != null) {
            open.add(Closeable { bt.close() })
            Thread { runCatching { while (run == mine) bt.accept().let { s -> taking(c, mine, s.inputStream, s.outputStream, Closeable { s.close() }) } } }.start()
        }
        return JSONObject().put("ok", true).put("wifi", tcp != null).put("bluetooth", bt != null).put("name", runCatching { ad?.name }.getOrNull() ?: tag).toString()
    }

    /** Lets phones that were never paired find this one for two minutes. Android asks the person itself. */
    fun visible(c: Context) = runCatching {
        c.startActivity(Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE).putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }.isSuccess

    private fun taking(c: Context, mine: Int, i: InputStream, o: OutputStream, s: Closeable) {
        synchronized(this) {
            if (busy || run != mine) { runCatching { s.close() }; return }
            busy = true
        }
        open.add(s)
        try {
            val dir = File(c.cacheDir, "nearby").apply { deleteRecursively(); mkdirs() }
            var offer = ""
            val files = ShareFlow.take(ShareWire(i, o, false), dir, { m ->
                offer = m
                JSONObject(m).optJSONArray("files")?.let { a -> (0 until a.length()).map { a.getJSONObject(it).optString("name") } } ?: emptyList()
            }, { e, t -> emit(e, "text" to t) }, ::wait)
            emit("got", "text" to offer, "files" to files.map { it.absolutePath })
        } catch (e: Exception) {
            if (run == mine) emit("error", "text" to plain(e))
        } finally {
            runCatching { s.close() }
            open.remove(s)
            busy = false
        }
    }

    /** Looks around: paired phones at once, then Wi-Fi and new Bluetooth ones as "near" events. */
    fun scan(c: Context) {
        stop()
        val ad = adapter(c)
        fun near(d: BluetoothDevice) {
            val n = runCatching { d.name }.getOrNull() ?: return
            emit("near", "name" to n, "at" to "bt:${d.address}", "paired" to (d.bondState == BluetoothDevice.BOND_BONDED))
        }
        if (ad != null) {
            runCatching { ad.bondedDevices.filter { it.bluetoothClass?.majorDeviceClass == 0x200 }.forEach(::near) } // 0x200 = phones
            val r = object : BroadcastReceiver() {
                @Suppress("DEPRECATION")
                override fun onReceive(x: Context, i: Intent) {
                    val d = i.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE) ?: return
                    if (d.bluetoothClass?.majorDeviceClass == 0x200) near(d)
                }
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= 33) c.registerReceiver(r, IntentFilter(BluetoothDevice.ACTION_FOUND), Context.RECEIVER_EXPORTED) else c.registerReceiver(r, IntentFilter(BluetoothDevice.ACTION_FOUND))
                open.add(Closeable { ad.cancelDiscovery(); c.unregisterReceiver(r) })
                ad.startDiscovery()
            }
        }
        runCatching {
            val nm = c.getSystemService(Context.NSD_SERVICE) as NsdManager
            val l = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(t: String) {}
                override fun onDiscoveryStopped(t: String) {}
                override fun onStartDiscoveryFailed(t: String, e: Int) {}
                override fun onStopDiscoveryFailed(t: String, e: Int) {}
                override fun onServiceLost(i: NsdServiceInfo) {}
                override fun onServiceFound(i: NsdServiceInfo) {
                    @Suppress("DEPRECATION")
                    nm.resolveService(i, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(x: NsdServiceInfo, e: Int) {}
                        override fun onServiceResolved(x: NsdServiceInfo) {
                            val h = x.host?.hostAddress ?: return
                            emit("near", "name" to x.serviceName.removePrefix("HES "), "at" to "ip:$h|${x.port}", "paired" to false)
                        }
                    })
                }
            }
            nm.discoverServices(NSD, NsdManager.PROTOCOL_DNS_SD, l)
            open.add(Closeable { nm.stopServiceDiscovery(l) })
        }
    }

    /** Sends to one found by [scan]. */
    fun send(c: Context, at: String, manifest: String, paths: List<String>) {
        stop()
        val mine = run
        busy = true
        Thread {
            try {
                if (at.startsWith("bt:")) {
                    val s = (adapter(c) ?: throw IOException("Turn on Bluetooth first.")).getRemoteDevice(at.substring(3)).createInsecureRfcommSocketToServiceRecord(BT)
                    open.add(Closeable { s.close() })
                    try { s.connect() } catch (e: IOException) { throw IOException("They did not answer. On the other phone, open HES, Share, RECEIVE.") }
                    ShareFlow.give(ShareWire(s.inputStream, s.outputStream, true), manifest, paths.map(::File), { e, t -> emit(e, "text" to t) }, ::wait)
                } else {
                    val s = Socket()
                    open.add(s)
                    s.connect(InetSocketAddress(at.substring(3).substringBeforeLast('|'), at.substringAfterLast('|').toInt()), 10_000)
                    s.soTimeout = 200_000
                    ShareFlow.give(ShareWire(s.getInputStream(), s.getOutputStream(), true), manifest, paths.map(::File), { e, t -> emit(e, "text" to t) }, ::wait)
                }
            } catch (e: Exception) {
                if (run == mine) emit("error", "text" to plain(e))
            } finally {
                if (run == mine) stop()
            }
        }.start()
    }

    private fun plain(e: Exception) = when {
        e is java.security.GeneralSecurityException -> "The line was not clean, so I stopped it. Try again."
        e is java.net.SocketTimeoutException -> "It took too long."
        e.message.isNullOrBlank() || e is java.io.EOFException || e.message!!.contains("socket", true) || e.message!!.contains("closed", true) -> "The other phone went away."
        else -> e.message!!
    }
}
