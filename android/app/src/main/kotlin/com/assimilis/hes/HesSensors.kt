package com.assimilis.hes

import android.Manifest
import android.app.NotificationManager
import android.bluetooth.BluetoothManager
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
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.telephony.TelephonyManager
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Everything the phone can sense, for HES and its addons: every hardware sensor (listed, and a short sample of the
 * useful ones), steps today, how the phone is held and moving, light, proximity, pressure, and the phone's own state
 * (battery, network and signal, Bluetooth, sound, Do Not Disturb, location when allowed, SIM). One sample takes about
 * a second; nothing listens in the background, so it costs no battery between reads.
 */
object HesSensors {
    private const val PREFS = "hes_sensors"
    private val main = Handler(Looper.getMainLooper())

    private val sampled = listOf(
        Sensor.TYPE_ACCELEROMETER, Sensor.TYPE_GYROSCOPE, Sensor.TYPE_MAGNETIC_FIELD, Sensor.TYPE_LIGHT,
        Sensor.TYPE_PROXIMITY, Sensor.TYPE_PRESSURE, Sensor.TYPE_AMBIENT_TEMPERATURE, Sensor.TYPE_RELATIVE_HUMIDITY,
        Sensor.TYPE_GRAVITY, Sensor.TYPE_LINEAR_ACCELERATION, Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_STEP_COUNTER,
        Sensor.TYPE_HEART_RATE,
    )

    private fun granted(c: Context, p: String) = c.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    /** Every sensor on this phone. */
    fun list(c: Context): String {
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val out = JSONArray()
        for (s in sm.getSensorList(Sensor.TYPE_ALL)) {
            out.put(JSONObject().apply {
                put("type", s.type); put("kind", s.stringType ?: ""); put("name", s.name); put("vendor", s.vendor)
                put("wakeUp", s.isWakeUpSensor); put("range", s.maximumRange.toDouble()); put("power", s.power.toDouble())
            })
        }
        return out.toString()
    }

    /** How loud media plays now, at once and without waking a sensor: read before and after HES speaks. */
    fun speakerLevel(c: Context): Map<String, Any> {
        val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        return mapOf("volume" to Math.round(100f * am.getStreamVolume(AudioManager.STREAM_MUSIC) / max), "headphones" to HesPlaces.earsOn(c), "music" to am.isMusicActive)
    }

    /** Samples the sensors for [ms] then calls [done] (on the main thread) with one JSON object. */
    fun snapshot(c: Context, ms: Long = 1200, done: (String) -> Unit) {
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val last = HashMap<Int, FloatArray>()
        val accelMag = ArrayList<Float>()
        val listener = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) {
                last[e.sensor.type] = e.values.clone()
                if (e.sensor.type == Sensor.TYPE_ACCELEROMETER && accelMag.size < 400) {
                    accelMag.add(sqrt(e.values[0] * e.values[0] + e.values[1] * e.values[1] + e.values[2] * e.values[2]))
                }
            }
            override fun onAccuracyChanged(s: Sensor?, a: Int) {}
        }
        for (t in sampled) {
            if (t == Sensor.TYPE_STEP_COUNTER && Build.VERSION.SDK_INT >= 29 && !granted(c, Manifest.permission.ACTIVITY_RECOGNITION)) continue
            if (t == Sensor.TYPE_HEART_RATE && !granted(c, Manifest.permission.BODY_SENSORS)) continue
            sm.getDefaultSensor(t)?.let { runCatching { sm.registerListener(listener, it, SensorManager.SENSOR_DELAY_UI) } }
        }
        main.postDelayed({
            runCatching { sm.unregisterListener(listener) }
            val j = runCatching { build(c, sm, last, accelMag) }.getOrElse { JSONObject().put("error", it.message ?: "$it") }
            done(j.toString())
        }, ms)
    }

    private fun build(c: Context, sm: SensorManager, last: Map<Int, FloatArray>, accelMag: List<Float>): JSONObject {
        val j = JSONObject()
        j.put("at", System.currentTimeMillis())
        fun v(t: Int) = last[t]
        fun arr(a: FloatArray?, n: Int = 3) = a?.let { JSONArray().apply { for (i in 0 until minOf(n, it.size)) put(Math.round(it[i] * 100) / 100.0) } }

        // Motion: how much the phone shakes over the sample.
        if (accelMag.size >= 4) {
            val mean = accelMag.average()
            val sd = sqrt(accelMag.map { (it - mean) * (it - mean) }.average())
            j.put("motion", when { sd < 0.08 -> "still"; sd < 0.6 -> "handheld"; sd < 2.5 -> "walking"; else -> "running or shaking" })
            j.put("shake", Math.round(sd * 100) / 100.0)
        }
        arr(v(Sensor.TYPE_ACCELEROMETER))?.let { j.put("accel", it) }
        arr(v(Sensor.TYPE_GYROSCOPE))?.let { j.put("gyro", it) }
        arr(v(Sensor.TYPE_MAGNETIC_FIELD))?.let { j.put("magnet", it) }
        arr(v(Sensor.TYPE_GRAVITY))?.let { j.put("gravity", it) }
        arr(v(Sensor.TYPE_LINEAR_ACCELERATION))?.let { j.put("linearAccel", it) }

        // Orientation: compass heading, pitch and roll, and a word for how it is held.
        val rot = FloatArray(9)
        var haveRot = false
        v(Sensor.TYPE_ROTATION_VECTOR)?.let { SensorManager.getRotationMatrixFromVector(rot, it); haveRot = true }
        if (!haveRot) {
            val a = v(Sensor.TYPE_ACCELEROMETER); val m = v(Sensor.TYPE_MAGNETIC_FIELD)
            if (a != null && m != null) haveRot = SensorManager.getRotationMatrix(rot, null, a, m)
        }
        if (haveRot) {
            val o = FloatArray(3)
            SensorManager.getOrientation(rot, o)
            val az = ((Math.toDegrees(o[0].toDouble()) + 360) % 360)
            val pitch = Math.toDegrees(o[1].toDouble()); val roll = Math.toDegrees(o[2].toDouble())
            j.put("heading", Math.round(az)); j.put("pitch", Math.round(pitch)); j.put("roll", Math.round(roll))
            j.put("compass", listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")[((az + 22.5) / 45).toInt() % 8])
        }
        v(Sensor.TYPE_ACCELEROMETER)?.let { a ->
            j.put("held", when {
                a[2] > 8.5 -> "flat, screen up"
                a[2] < -8.5 -> "flat, screen down"
                abs(a[0]) > 6.5 -> "landscape"
                a[1] > 6.5 -> "upright"
                a[1] < -6.5 -> "upside down"
                else -> "tilted"
            })
        }
        v(Sensor.TYPE_LIGHT)?.let { val lx = it[0]; j.put("lightLux", Math.round(lx)); j.put("light", when { lx < 5 -> "dark"; lx < 50 -> "dim"; lx < 1000 -> "indoor"; else -> "bright / outdoors" }) }
        v(Sensor.TYPE_PROXIMITY)?.let { p -> val max = sm.getDefaultSensor(Sensor.TYPE_PROXIMITY)?.maximumRange ?: 5f; j.put("near", p[0] < max && p[0] < 3f) }
        v(Sensor.TYPE_PRESSURE)?.let { j.put("pressureHpa", Math.round(it[0] * 10) / 10.0); j.put("altitudeM", Math.round(SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, it[0]))) }
        v(Sensor.TYPE_AMBIENT_TEMPERATURE)?.let { j.put("airTempC", Math.round(it[0] * 10) / 10.0) }
        v(Sensor.TYPE_RELATIVE_HUMIDITY)?.let { j.put("humidity", Math.round(it[0])) }
        v(Sensor.TYPE_HEART_RATE)?.let { if (it[0] > 0) j.put("heartRate", Math.round(it[0])) }
        v(Sensor.TYPE_STEP_COUNTER)?.let { j.put("stepsToday", stepsToday(c, it[0].toLong())) }
        if (!j.has("stepsToday")) storedSteps(c)?.let { j.put("stepsToday", it); j.put("stepsStale", true) }

        device(c, j)
        return j
    }

    /** Today's steps from the hardware counter (which counts since boot): a baseline per day, carried over reboots. */
    fun stepsToday(c: Context, counter: Long): Long {
        val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val today = day()
        var base = p.getLong("base", -1)
        var carry = p.getLong("carry", 0)
        val lastV = p.getLong("last", -1)
        if (p.getString("day", "") != today || base < 0) {
            base = counter; carry = 0
        } else if (counter < lastV) {
            carry += (lastV - base).coerceAtLeast(0) // the phone restarted: keep what was counted
            base = 0
        }
        val steps = carry + (counter - base).coerceAtLeast(0)
        p.edit().putString("day", today).putLong("base", base).putLong("carry", carry).putLong("last", counter).putLong("steps", steps).apply()
        return steps
    }

    fun storedSteps(c: Context): Long? {
        val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return if (p.getString("day", "") == day()) p.getLong("steps", 0) else null
    }

    private fun day(): String {
        val k = Calendar.getInstance()
        return "%04d-%02d-%02d".format(k.get(Calendar.YEAR), k.get(Calendar.MONTH) + 1, k.get(Calendar.DAY_OF_MONTH))
    }

    /** The phone's own state. Each part is optional: a missing permission just leaves it out. */
    fun device(c: Context, j: JSONObject) {
        runCatching {
            val b = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val bm = c.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            j.put("battery", bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
            val status = b?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
            j.put("charging", status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL)
            b?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1)?.takeIf { it > 0 }?.let { j.put("batteryTempC", it / 10.0) }
        }
        runCatching {
            val pm = c.getSystemService(Context.POWER_SERVICE) as PowerManager
            j.put("screenOn", pm.isInteractive); j.put("powerSaver", pm.isPowerSaveMode)
        }
        runCatching {
            val cm = c.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            j.put("network", when {
                caps == null -> "offline"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile data"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                else -> "other"
            })
            caps?.let { j.put("downKbps", it.linkDownstreamBandwidthKbps); j.put("vpn", it.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) }
        }
        runCatching {
            val tm = c.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
            j.put("carrier", tm.networkOperatorName ?: "")
            j.put("simOperator", tm.simOperator ?: "")
            j.put("simCountry", tm.simCountryIso ?: "")
            j.put("simState", tm.simState)
            if (Build.VERSION.SDK_INT >= 28) tm.signalStrength?.let { j.put("signalBars", it.level) } // 0–4
            j.put("roaming", tm.isNetworkRoaming)
        }
        runCatching {
            val bt = (c.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            j.put("bluetooth", bt?.isEnabled == true)
        }
        runCatching {
            val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            j.put("ringer", when (am.ringerMode) { AudioManager.RINGER_MODE_SILENT -> "silent"; AudioManager.RINGER_MODE_VIBRATE -> "vibrate"; else -> "normal" })
            j.put("mediaVolume", Math.round(100.0 * am.getStreamVolume(AudioManager.STREAM_MUSIC) / am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)))
            j.put("musicPlaying", am.isMusicActive)
            val outs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
            j.put("headphones", outs.any { it == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || it == AudioDeviceInfo.TYPE_WIRED_HEADSET || it == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it == AudioDeviceInfo.TYPE_USB_HEADSET })
        }
        runCatching {
            val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            j.put("doNotDisturb", nm.currentInterruptionFilter > NotificationManager.INTERRUPTION_FILTER_ALL)
        }
        runCatching { j.put("brightness", Settings.System.getInt(c.contentResolver, Settings.System.SCREEN_BRIGHTNESS)) }
        lastLocation(c)?.let { l -> j.put("location", locJson(l)) }
    }

    fun locJson(l: Location): JSONObject = JSONObject().apply {
        put("lat", Math.round(l.latitude * 1e5) / 1e5); put("lng", Math.round(l.longitude * 1e5) / 1e5)
        put("accuracyM", Math.round(l.accuracy)); put("ageMin", (System.currentTimeMillis() - l.time) / 60000)
        if (l.hasSpeed()) { put("speedKmh", Math.round(l.speed * 3.6 * 10) / 10.0) }
        if (l.hasAltitude()) put("altitudeM", Math.round(l.altitude))
        put("maps", "https://maps.google.com/?q=${l.latitude},${l.longitude}")
    }

    fun hasLocation(c: Context) = granted(c, Manifest.permission.ACCESS_FINE_LOCATION) || granted(c, Manifest.permission.ACCESS_COARSE_LOCATION)

    @Suppress("MissingPermission")
    fun lastLocation(c: Context): Location? {
        if (!hasLocation(c)) return null
        val lm = c.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            .mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }
            .maxByOrNull { it.time }
    }

    /** A fresh fix (up to ~20 s), falling back to the last known one. [done] runs on the main thread. */
    @Suppress("MissingPermission")
    fun currentLocation(c: Context, done: (Location?) -> Unit) {
        if (!hasLocation(c)) { done(null); return }
        val lm = c.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        var finished = false
        fun finish(l: Location?) { if (!finished) { finished = true; done(l ?: lastLocation(c)) } }
        main.postDelayed({ finish(null) }, 20_000)
        if (Build.VERSION.SDK_INT >= 30) {
            val provider = if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) LocationManager.GPS_PROVIDER else LocationManager.NETWORK_PROVIDER
            runCatching { lm.getCurrentLocation(provider, null, c.mainExecutor) { finish(it) } }.onFailure { finish(null) }
        } else {
            finish(null)
        }
    }
}
