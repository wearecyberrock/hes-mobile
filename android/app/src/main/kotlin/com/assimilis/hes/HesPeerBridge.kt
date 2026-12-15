package com.assimilis.hes

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread
import kotlin.random.Random

/**
 * Offline-first peer-to-peer multiplayer bridge for HES forged addons (`window.hesPeer`).
 *
 * Transport 1 (Primary): Local Wi-Fi / Hotspot TCP-JSON room server + Android NsdManager (`_hesgame._tcp.`)
 * discovery with a 4-digit join code (zero internet or Play Services required).
 * Transport 2 (Fallback): Bluetooth Classic RFCOMM socket (standard SPP UUID) for direct phone-to-phone play
 * when no Wi-Fi network or hotspot is shared.
 *
 * Payloads are strictly bounded (<= 4 KB UTF-8 JSON) and broadcast at up to 30 Hz.
 */
object HesPeerBridge {
    private const val SERVICE_TYPE = "_hesgame._tcp."
    private const val MAX_MSG_BYTES = 4096
    private val BT_UUID: UUID = UUID.fromString("9e8c3f20-4c6e-4c13-b122-9f4802a7c801")
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile private var hosting = false
    @Volatile private var roomCode = ""
    @Volatile private var roomGame = ""
    @Volatile private var roomPort = 0
    @Volatile private var myPeerId = "peer_${Random.nextInt(1000, 9999)}"
    @Volatile private var serverSocket: ServerSocket? = null
    @Volatile private var btServerSocket: BluetoothServerSocket? = null
    @Volatile private var clientSocket: Socket? = null
    @Volatile private var btClientSocket: BluetoothSocket? = null
    @Volatile private var nsdManager: NsdManager? = null
    @Volatile private var regListener: NsdManager.RegistrationListener? = null
    @Volatile private var discListener: NsdManager.DiscoveryListener? = null
    @Volatile private var multicastLock: WifiManager.MulticastLock? = null

    private data class PeerConn(
        val id: String,
        val transport: String,
        val writer: BufferedWriter,
        val closeFn: () -> Unit,
    )

    private val peers = CopyOnWriteArrayList<PeerConn>()
    private val discoveredRooms = ConcurrentHashMap<String, JSONObject>()

    private fun emit(event: JSONObject) {
        mainHandler.post {
            HesChannel.emitPeerEvent(event.toString())
        }
    }

    private fun localIpv4(): String {
        return runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return ""
            for (iface in ifaces) {
                if (!iface.isUp || iface.isLoopback) continue
                for (addr in iface.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip.startsWith("192.168.") || ip.startsWith("10.") || ip.startsWith("172.") || ip.startsWith("100.")) {
                            return ip
                        }
                    }
                }
            }
            ""
        }.getOrDefault("")
    }

    /** Starts hosting a multiplayer room over Wi-Fi LAN (+ NSD broadcast) and optional Bluetooth RFCOMM. */
    @SuppressLint("MissingPermission")
    fun host(ctx: Context, gameName: String, customCode: String = ""): String {
        leave()
        roomGame = gameName.trim().ifEmpty { "HES Game" }.take(32)
        roomCode = customCode.trim().take(6).ifEmpty { "%04d".format(Random.nextInt(1000, 9999)) }
        myPeerId = "host_$roomCode"
        hosting = true

        val srv = ServerSocket(0)
        serverSocket = srv
        roomPort = srv.localPort
        val hostIp = localIpv4()

        // Accept TCP LAN peers
        thread(name = "hes-peer-tcp-accept", isDaemon = true) {
            while (hosting && !srv.isClosed) {
                val sock = runCatching { srv.accept() }.getOrNull() ?: break
                sock.tcpNoDelay = true
                attachTcpPeer(sock, isHostSide = true)
            }
        }

        // Register NSD service on Wi-Fi LAN
        runCatching {
            val nm = ctx.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
            if (nm != null) {
                nsdManager = nm
                val info = NsdServiceInfo().apply {
                    serviceName = "HES_${roomCode}_${roomGame.replace(Regex("[^A-Za-z0-9]"), "").take(12)}"
                    serviceType = SERVICE_TYPE
                    port = roomPort
                }
                val listener = object : NsdManager.RegistrationListener {
                    override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {}
                    override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                    override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
                    override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                }
                regListener = listener
                nm.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
            }
        }

        // Optional Bluetooth Classic RFCOMM server fallback (silent no-op if BT off or permission missing)
        runCatching {
            val bm = ctx.applicationContext.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter: BluetoothAdapter? = bm?.adapter
            if (adapter != null && adapter.isEnabled) {
                val bss = adapter.listenUsingInsecureRfcommWithServiceRecord("HES_$roomCode", BT_UUID)
                btServerSocket = bss
                thread(name = "hes-peer-bt-accept", isDaemon = true) {
                    while (hosting) {
                        val bsock = runCatching { bss.accept() }.getOrNull() ?: break
                        attachBtPeer(bsock, isHostSide = true)
                    }
                }
            }
        }

        val res = JSONObject()
            .put("ok", true)
            .put("role", "host")
            .put("code", roomCode)
            .put("game", roomGame)
            .put("ip", hostIp)
            .put("port", roomPort)
            .put("peerId", myPeerId)
            .put("btReady", btServerSocket != null)
        emit(JSONObject().put("event", "hosted").put("room", res))
        return res.toString()
    }

    /** Scans LAN NSD (`_hesgame._tcp.`) and paired Bluetooth devices for active HES rooms. */
    @SuppressLint("MissingPermission")
    fun scan(ctx: Context): String {
        stopScan()
        discoveredRooms.clear()

        // Acquire multicast lock briefly for mDNS discovery
        runCatching {
            val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            multicastLock = wm?.createMulticastLock("hes_peer_nsd")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        }

        runCatching {
            val nm = ctx.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
            if (nm != null) {
                nsdManager = nm
                val dl = object : NsdManager.DiscoveryListener {
                    override fun onDiscoveryStarted(regType: String) {}
                    override fun onDiscoveryStopped(serviceType: String) {}
                    override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
                    override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
                    override fun onServiceLost(service: NsdServiceInfo) {
                        discoveredRooms.remove(service.serviceName)
                    }
                    override fun onServiceFound(service: NsdServiceInfo) {
                        if (!service.serviceName.startsWith("HES_")) return
                        @Suppress("DEPRECATION")
                        nm.resolveService(service, object : NsdManager.ResolveListener {
                            override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                            override fun onServiceResolved(info: NsdServiceInfo) {
                                val hostAddr = info.host?.hostAddress ?: return
                                val parts = info.serviceName.split("_")
                                val code = parts.getOrNull(1) ?: info.serviceName
                                val game = parts.getOrNull(2) ?: "HES"
                                val obj = JSONObject()
                                    .put("id", info.serviceName)
                                    .put("code", code)
                                    .put("game", game)
                                    .put("transport", "wifi")
                                    .put("ip", hostAddr)
                                    .put("port", info.port)
                                discoveredRooms[info.serviceName] = obj
                                emit(JSONObject().put("event", "room").put("room", obj))
                            }
                        })
                    }
                }
                discListener = dl
                nm.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, dl)
            }
        }

        // Also surface paired Bluetooth devices as direct-join candidates
        val btList = JSONArray()
        runCatching {
            val bm = ctx.applicationContext.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = bm?.adapter
            if (adapter != null && adapter.isEnabled) {
                for (dev in adapter.bondedDevices.orEmpty()) {
                    val obj = JSONObject()
                        .put("id", "bt_${dev.address}")
                        .put("code", dev.name ?: dev.address)
                        .put("game", "Bluetooth Direct")
                        .put("transport", "bluetooth")
                        .put("address", dev.address)
                    discoveredRooms["bt_${dev.address}"] = obj
                    btList.put(obj)
                }
            }
        }

        val arr = JSONArray()
        for (v in discoveredRooms.values) arr.put(v)
        return JSONObject().put("ok", true).put("rooms", arr).toString()
    }

    /** Joins a discovered room by 4-digit code, IP:port, or Bluetooth MAC address. */
    @SuppressLint("MissingPermission")
    fun join(ctx: Context, target: String, port: Int = 0): String {
        leave()
        myPeerId = "peer_${Random.nextInt(1000, 9999)}"
        val t = target.trim()
        if (t.isEmpty()) return JSONObject().put("ok", false).put("error", "Enter a room code or IP:port").toString()

        // Match discovered room by code or id first
        val match = discoveredRooms.values.firstOrNull {
            it.optString("code").equals(t, ignoreCase = true) ||
                it.optString("id").equals(t, ignoreCase = true) ||
                it.optString("address").equals(t, ignoreCase = true)
        }

        if (match != null && match.optString("transport") == "bluetooth") {
            return joinBluetooth(ctx, match.optString("address"))
        }
        if (t.matches(Regex("^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$"))) {
            return joinBluetooth(ctx, t)
        }

        val hostIp: String
        val hostPort: Int
        if (match != null) {
            hostIp = match.optString("ip")
            hostPort = match.optInt("port", port)
        } else if (t.contains(":")) {
            val parts = t.split(":")
            hostIp = parts[0].trim()
            hostPort = parts.getOrNull(1)?.trim()?.toIntOrNull() ?: port
        } else {
            return JSONObject().put("ok", false).put("error", "Room \"$t\" not found on Wi-Fi yet. Tap Scan or enter Host IP:Port.").toString()
        }

        if (hostIp.isEmpty() || hostPort <= 0) {
            return JSONObject().put("ok", false).put("error", "Invalid host address or port.").toString()
        }

        return runCatching {
            val sock = Socket(hostIp, hostPort)
            sock.tcpNoDelay = true
            clientSocket = sock
            attachTcpPeer(sock, isHostSide = false)
            JSONObject().put("ok", true).put("role", "client").put("transport", "wifi").put("peerId", myPeerId).put("ip", hostIp).put("port", hostPort).toString()
        }.getOrElse {
            JSONObject().put("ok", false).put("error", it.message ?: "Could not connect to $hostIp:$hostPort").toString()
        }
    }

    @SuppressLint("MissingPermission")
    private fun joinBluetooth(ctx: Context, address: String): String {
        return runCatching {
            val bm = ctx.applicationContext.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = bm?.adapter ?: return JSONObject().put("ok", false).put("error", "Bluetooth unavailable").toString()
            val dev = adapter.getRemoteDevice(address)
            val sock = dev.createInsecureRfcommSocketToServiceRecord(BT_UUID)
            runCatching { adapter.cancelDiscovery() }
            sock.connect()
            btClientSocket = sock
            attachBtPeer(sock, isHostSide = false)
            JSONObject().put("ok", true).put("role", "client").put("transport", "bluetooth").put("peerId", myPeerId).put("address", address).toString()
        }.getOrElse {
            JSONObject().put("ok", false).put("error", it.message ?: "Bluetooth join failed").toString()
        }
    }

    private fun attachTcpPeer(sock: Socket, isHostSide: Boolean) {
        val id = "tcp_${sock.inetAddress?.hostAddress ?: "peer"}_${sock.port}"
        val writer = BufferedWriter(OutputStreamWriter(sock.getOutputStream(), Charsets.UTF_8))
        val reader = BufferedReader(InputStreamReader(sock.getInputStream(), Charsets.UTF_8))
        val conn = PeerConn(id, "wifi", writer) { runCatching { sock.close() } }
        peers.add(conn)
        emit(JSONObject().put("event", "join").put("peerId", id).put("transport", "wifi").put("count", peers.size))
        thread(name = "hes-peer-read-$id", isDaemon = true) {
            try {
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.length > MAX_MSG_BYTES * 2) continue
                    val parsed = runCatching { JSONObject(line) }.getOrNull() ?: JSONObject().put("raw", line)
                    emit(JSONObject().put("event", "data").put("from", id).put("data", parsed))
                    if (isHostSide) relayExcept(id, line)
                }
            } catch (_: Throwable) {
            } finally {
                peers.remove(conn)
                conn.closeFn()
                emit(JSONObject().put("event", "leave").put("peerId", id).put("count", peers.size))
            }
        }
    }

    private fun attachBtPeer(sock: BluetoothSocket, isHostSide: Boolean) {
        val id = "bt_${sock.remoteDevice?.address ?: Random.nextInt(1000, 9999)}"
        val writer = BufferedWriter(OutputStreamWriter(sock.outputStream, Charsets.UTF_8))
        val reader = BufferedReader(InputStreamReader(sock.inputStream, Charsets.UTF_8))
        val conn = PeerConn(id, "bluetooth", writer) { runCatching { sock.close() } }
        peers.add(conn)
        emit(JSONObject().put("event", "join").put("peerId", id).put("transport", "bluetooth").put("count", peers.size))
        thread(name = "hes-peer-btread-$id", isDaemon = true) {
            try {
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.length > MAX_MSG_BYTES * 2) continue
                    val parsed = runCatching { JSONObject(line) }.getOrNull() ?: JSONObject().put("raw", line)
                    emit(JSONObject().put("event", "data").put("from", id).put("data", parsed))
                    if (isHostSide) relayExcept(id, line)
                }
            } catch (_: Throwable) {
            } finally {
                peers.remove(conn)
                conn.closeFn()
                emit(JSONObject().put("event", "leave").put("peerId", id).put("count", peers.size))
            }
        }
    }

    private fun relayExcept(senderId: String, line: String) {
        for (p in peers) {
            if (p.id == senderId) continue
            runCatching {
                synchronized(p.writer) {
                    p.writer.write(line)
                    p.writer.newLine()
                    p.writer.flush()
                }
            }
        }
    }

    /** Sends a JSON payload (<= 4 KB) to all connected peers. */
    fun send(payloadJson: String): Boolean {
        val clean = payloadJson.replace("\n", " ").replace("\r", " ")
        if (clean.toByteArray(Charsets.UTF_8).size > MAX_MSG_BYTES) return false
        var sent = false
        for (p in peers) {
            runCatching {
                synchronized(p.writer) {
                    p.writer.write(clean)
                    p.writer.newLine()
                    p.writer.flush()
                }
                sent = true
            }
        }
        return sent
    }

    fun stopScan() {
        runCatching {
            val nm = nsdManager
            val dl = discListener
            if (nm != null && dl != null) nm.stopServiceDiscovery(dl)
        }
        discListener = null
        runCatching {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        }
        multicastLock = null
    }

    fun leave() {
        hosting = false
        stopScan()
        runCatching {
            val nm = nsdManager
            val rl = regListener
            if (nm != null && rl != null) nm.unregisterService(rl)
        }
        regListener = null
        for (p in peers) p.closeFn()
        peers.clear()
        runCatching { serverSocket?.close() }
        runCatching { btServerSocket?.close() }
        runCatching { clientSocket?.close() }
        runCatching { btClientSocket?.close() }
        serverSocket = null
        btServerSocket = null
        clientSocket = null
        btClientSocket = null
        roomCode = ""
        roomPort = 0
    }
}
