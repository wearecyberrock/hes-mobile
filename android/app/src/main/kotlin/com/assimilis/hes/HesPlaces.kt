package com.assimilis.hes

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import java.util.Calendar
import android.os.BatteryManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Where the phone is, kept on the phone only (lib/hes/engine/places.dart learns from it).
 *
 * Android hands over a position when the phone moved, at most every few minutes, so it costs little battery. Each one is
 * a line in a private file that Dart collects. Arriving at or leaving a known place fires [HesTriggers].
 */
object HesPlaces {
    private const val PREFS = "hes_places"
    private const val FILE = "hes_places.jsonl"
    private const val MAX_BYTES = 600_000L

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun file(c: Context) = File(c.filesDir, FILE)
    fun on(c: Context) = prefs(c).getBoolean("on", false)

    /** Dart sends the known places [{id, lat, lng, r}] and whether to follow. */
    fun configure(c: Context, on: Boolean, places: String) {
        prefs(c).edit().putBoolean("on", on).putString("places", places).apply()
        start(c)
    }

    private fun pending(c: Context) = PendingIntent.getBroadcast(
        c, 7301, Intent(c, HesPlaceReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0),
    )

    @Suppress("MissingPermission")
    fun start(c: Context) {
        val lm = c.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val p = pending(c)
        runCatching { lm.removeUpdates(p) }
        if (!on(c) || !HesSensors.hasLocation(c)) return
        val all = lm.allProviders
        val use = if (Build.VERSION.SDK_INT >= 31 && LocationManager.FUSED_PROVIDER in all) listOf(LocationManager.FUSED_PROVIDER)
        else listOf(LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER).filter { it in all }
        for (x in use) runCatching { lm.requestLocationUpdates(x, 2 * 60_000L, 40f, p) }
    }

    /** The id of the known place the phone is in now, or "". */
    fun inside(c: Context): String = prefs(c).getString("in", "") ?: ""

    fun wipe(c: Context) {
        file(c).delete()
        prefs(c).edit().remove("in").apply()
    }

    /** One position: write it down with the step counter, and see whether a known place was reached or left. */
    fun point(c: Context, l: Location, steps: Long?) {
        if (!on(c) || (l.hasAccuracy() && l.accuracy > 250)) return
        synchronized(this) {
            val f = file(c)
            if (f.length() > MAX_BYTES) { // HES was not opened for weeks: keep the newest half
                val keep = f.readLines().let { it.drop(it.size / 2) }
                f.writeText(keep.joinToString("\n") + "\n")
            }
            f.appendText(JSONObject().put("t", l.time).put("lat", l.latitude).put("lng", l.longitude).put("acc", if (l.hasAccuracy()) l.accuracy.toInt() else 50).apply { steps?.let { put("s", it) } }.toString() + "\n")
        }
        val list = runCatching { JSONArray(prefs(c).getString("places", "[]")) }.getOrDefault(JSONArray())
        val places = (0 until list.length()).mapNotNull { list.optJSONObject(it) }.map { PlaceRules.Spot(it.optString("id"), it.optDouble("lat"), it.optDouble("lng"), it.optDouble("r", 100.0)) }
        val was = prefs(c).getString("in", "") ?: ""
        val now = PlaceRules.inside(places, was, l.latitude, l.longitude, if (l.hasAccuracy()) l.accuracy.toDouble() else 50.0)
        if (now == was) return
        prefs(c).edit().putString("in", now).apply()
        if (was.isNotEmpty()) HesTriggers.fire(c, "leave", was)
        if (now.isNotEmpty()) HesTriggers.fire(c, "arrive", now)
    }

    fun drain(c: Context): String = synchronized(this) {
        val f = file(c)
        if (!f.exists()) return "[]"
        val t = f.readLines().filter { it.startsWith("{") && it.endsWith("}") }.joinToString(",", "[", "]")
        f.delete()
        t
    }

    /** Reads the step counter once (it counts since the phone started). */
    fun steps(c: Context, done: (Long?) -> Unit) {
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val s = sm.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
        if (s == null || (Build.VERSION.SDK_INT >= 29 && c.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED)) return done(null)
        val main = Handler(Looper.getMainLooper())
        var over = false
        lateinit var l: SensorEventListener
        fun end(v: Long?) { if (!over) { over = true; sm.unregisterListener(l); done(v) } }
        l = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) = end(e.values[0].toLong())
            override fun onAccuracyChanged(s: Sensor?, a: Int) {}
        }
        sm.registerListener(l, s, SensorManager.SENSOR_DELAY_FASTEST, main)
        main.postDelayed({ end(null) }, 1500)
    }

    /** The Wi-Fi networks around, as {id: strength}: the fingerprint of a room. Ids are shortened hashes. */
    @Suppress("MissingPermission", "DEPRECATION")
    fun wifi(c: Context, done: (Map<String, Int>) -> Unit) {
        val wm = c.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        fun read() = runCatching { wm.scanResults }.getOrNull().orEmpty().filter { (android.os.SystemClock.elapsedRealtime() - it.timestamp / 1000) < 45_000 }
            .associate { Integer.toHexString(it.BSSID.orEmpty().hashCode()) to it.level }
        if (!HesSensors.hasLocation(c)) return done(emptyMap())
        // Android allows 4 scans in 2 minutes; when it says no, the last results are used.
        val asked = runCatching { wm.startScan() }.getOrDefault(false)
        Handler(Looper.getMainLooper()).postDelayed({ done(read()) }, if (asked) 3500 else 200)
    }
}

/** Pure decisions, unit-tested. */
object PlaceRules {
    data class Spot(val id: String, val lat: Double, val lng: Double, val r: Double)

    fun metres(a: Double, b: Double, c: Double, d: Double): Double {
        val p = Math.PI / 180
        val x = sin((c - a) * p / 2)
        val y = sin((d - b) * p / 2)
        return 2 * 6_371_000 * asin(sqrt(x * x + cos(a * p) * cos(c * p) * y * y))
    }

    /** The place the phone is in, or "". Leaving needs to be clearly outside, so a jumpy signal does not flip it. */
    fun inside(places: List<Spot>, was: String, lat: Double, lng: Double, acc: Double): String {
        places.firstOrNull { it.id == was }?.let { if (metres(it.lat, it.lng, lat, lng) <= it.r + 60 + acc.coerceAtMost(100.0)) return was }
        if (acc > 150) return "" // too vague to say they arrived somewhere
        return places.map { it to metres(it.lat, it.lng, lat, lng) }.filter { it.second <= it.first.r }.minByOrNull { it.second }?.first?.id ?: ""
    }
}

/** The plain part of what a trigger waits for, tested without a phone. */
object TriggerRules {
    /** [from], [has] and [app] are lower case and empty when they do not matter. */
    fun words(from: String, has: String, app: String, info: Map<String, String>): Boolean {
        fun inside(want: String, vararg keys: String) = want.isEmpty() || keys.any { info[it].orEmpty().lowercase().contains(want) }
        return inside(from, "from") && inside(has, "message", "event") && inside(app, "app")
    }

    /** Minutes of the day (-1 = any; may run over midnight) and weekdays 1-7 from Monday (empty = any). */
    fun time(from: Int, to: Int, days: List<Int>, minute: Int, day: Int): Boolean {
        if (days.isNotEmpty() && day !in days) return false
        if (from < 0 || to < 0 || from == to) return true
        return if (from < to) minute in from until to else minute >= from || minute < to
    }

    /** Puts what happened into a popup's words: {from}, {message}, {event}, {app}. Unknown ones become nothing. */
    fun fill(text: String, info: Map<String, String>): String = Regex("\\{(from|message|event|app)\\}").replace(text) { info[it.groupValues[1]].orEmpty() }.trim()
}

class HesPlaceReceiver : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(c: Context, i: Intent) {
        val l = i.getParcelableExtra<Location>(LocationManager.KEY_LOCATION_CHANGED) ?: return
        val app = c.applicationContext
        val hold = goAsync()
        HesPlaces.steps(app) { s ->
            runCatching { HesPlaces.point(app, l, s) }
            hold.finish()
        }
    }
}

/**
 * Something happened that a popup or a job may be waiting for. Kinds: arrive, leave (value = place id), charge_on,
 * charge_off, headphones_on, headphones_off, battery_low, message ({from, has, app}), event ({has, before}), slipping,
 * wake. The same list is in lib/hes/engine/triggers.dart. [info] fills {from}, {message} and {event} in a popup's words.
 */
object HesTriggers {
    private val last = HashMap<String, Long>()

    fun fire(c: Context, kind: String, value: String = "", info: Map<String, String> = emptyMap()) {
        val now = System.currentTimeMillis()
        val key = "$kind:$value:${info.values.joinToString("|").hashCode()}"
        synchronized(last) {
            if (now - (last[key] ?: 0L) < 5 * 60_000L) return // a loose cable or a jumpy signal counts once
            last[key] = now
            if (last.size > 300) last.entries.removeAll { now - it.value > 5 * 60_000L }
        }
        runCatching { HesAlerts.trigger(c, kind, value, info) }
        runCatching { HesJobs.trigger(c, kind, value, info) }
        Handler(Looper.getMainLooper()).post { runCatching { HesChannel.channel?.invokeMethod("trigger", mapOf("kind" to kind, "value" to value)) } }
    }

    fun matches(c: Context, w: JSONObject?, kind: String, value: String, info: Map<String, String> = emptyMap()): Boolean {
        if (w == null || w.optString("kind") != kind || !w.optString("place").let { it.isEmpty() || it == value }) return false
        if (!TriggerRules.words(w.optString("from"), w.optString("has"), w.optString("app"), info)) return false
        if (kind == "event" && w.optInt("before", 15) != (info["before"]?.toIntOrNull() ?: -1)) return false
        val r = w.optJSONObject("if") ?: return true
        val days = r.optJSONArray("days")?.let { a -> (0 until a.length()).map { a.optInt(it) } } ?: emptyList()
        val t = Calendar.getInstance()
        if (!TriggerRules.time(r.optInt("from", -1), r.optInt("to", -1), days, t.get(Calendar.HOUR_OF_DAY) * 60 + t.get(Calendar.MINUTE), (t.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1)) return false
        if (r.has("at") && HesPlaces.inside(c) != r.optString("at")) return false
        if (r.has("charging") && (c.getSystemService(Context.BATTERY_SERVICE) as BatteryManager).isCharging != r.optBoolean("charging")) return false
        if (r.has("headphones") && (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager).getDevices(AudioManager.GET_DEVICES_OUTPUTS).any(::ears) != r.optBoolean("headphones")) return false
        return true
    }

    private var power: BroadcastReceiver? = null
    private var audio: AudioDeviceCallback? = null

    /** Charging and headphones, watched while HES's accessibility service runs. */
    fun start(c: Context) {
        stop(c)
        power = object : BroadcastReceiver() {
            override fun onReceive(x: Context, i: Intent) = fire(c, when (i.action) { Intent.ACTION_POWER_CONNECTED -> "charge_on"; Intent.ACTION_BATTERY_LOW -> "battery_low"; else -> "charge_off" })
        }.also { runCatching { c.registerReceiver(it, IntentFilter().apply { addAction(Intent.ACTION_POWER_CONNECTED); addAction(Intent.ACTION_POWER_DISCONNECTED); addAction(Intent.ACTION_BATTERY_LOW) }) } }
        val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        var first = true // Android reports what is already there when the callback starts
        audio = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(d: Array<out AudioDeviceInfo>) { if (!first && d.any(::ears)) { fire(c, "headphones_on"); HesChannel.ears(true) }; first = false }
            override fun onAudioDevicesRemoved(d: Array<out AudioDeviceInfo>) { if (d.any(::ears)) { fire(c, "headphones_off"); HesChannel.ears(false) } }
        }.also { am.registerAudioDeviceCallback(it, Handler(Looper.getMainLooper())) }
    }

    fun earsOn(c: Context) = (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager).getDevices(AudioManager.GET_DEVICES_OUTPUTS).any(::ears)

    private fun ears(d: AudioDeviceInfo) = d.isSink && d.type in setOf(
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_USB_HEADSET, 26, // 26 = TYPE_BLE_HEADSET
    )

    fun stop(c: Context) {
        power?.let { runCatching { c.unregisterReceiver(it) } }
        audio?.let { (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager).unregisterAudioDeviceCallback(it) }
        power = null
        audio = null
    }
}

/** Counts steps and turns on a short walk indoors, so HES can learn the way from one room to another. */
object HesWalk {
    private var listener: SensorEventListener? = null
    private val steps = ArrayList<Pair<Long, Int>>() // when, heading
    private var heading = 0
    private var low = 0f
    private var high = 0f
    private var started = 0L

    fun start(c: Context): String? {
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val step = sm.getDefaultSensor(Sensor.TYPE_STEP_DETECTOR) ?: return "This phone has no step sensor."
        if (Build.VERSION.SDK_INT >= 29 && c.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED) return "Allow Physical activity for HES first."
        stop(c)
        steps.clear(); low = 0f; high = 0f; started = System.currentTimeMillis()
        val rot = FloatArray(9)
        val ori = FloatArray(3)
        listener = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) {
                when (e.sensor.type) {
                    Sensor.TYPE_STEP_DETECTOR -> steps.add(System.currentTimeMillis() to heading)
                    Sensor.TYPE_ROTATION_VECTOR -> {
                        SensorManager.getRotationMatrixFromVector(rot, e.values)
                        SensorManager.getOrientation(rot, ori)
                        heading = ((Math.toDegrees(ori[0].toDouble()) + 360) % 360).toInt()
                    }
                    Sensor.TYPE_PRESSURE -> { if (low == 0f) low = e.values[0]; high = e.values[0] }
                }
            }
            override fun onAccuracyChanged(s: Sensor?, a: Int) {}
        }
        for (s in listOfNotNull(step, sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR), sm.getDefaultSensor(Sensor.TYPE_PRESSURE))) sm.registerListener(listener, s, SensorManager.SENSOR_DELAY_UI)
        return null
    }

    fun count() = steps.size

    /** {steps, seconds, headings: [one per step], climbM}. */
    fun stop(c: Context): Map<String, Any?> {
        listener?.let { (c.getSystemService(Context.SENSOR_SERVICE) as SensorManager).unregisterListener(it) }
        listener = null
        val climb = if (low > 0 && high > 0) SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, high) - SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, low) else 0f
        return mapOf("steps" to steps.size, "seconds" to ((System.currentTimeMillis() - started) / 1000).toInt(), "headings" to steps.map { it.second }, "climbM" to climb.toDouble())
    }
}
