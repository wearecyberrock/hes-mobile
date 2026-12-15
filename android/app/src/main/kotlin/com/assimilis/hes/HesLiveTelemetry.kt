package com.assimilis.hes

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.BatteryManager
import android.os.Build
import java.util.Calendar
import java.util.UUID
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Real-time live telemetry stream for HES:
 * - Hardware step counter + step detector (updates live step bar every step while walking!)
 * - Live accelerometer cadence -> activity classification (`still` | `walking` | `running`)
 * - On-phone heart rate sensor + connected wearables (Samsung Galaxy Watch, Wear OS, BLE GATT HR 0x180D)
 * - Ambient light & battery level
 * Zero battery impact when stopped: sensors are only registered while the live stream is active.
 */
object HesLiveTelemetry : SensorEventListener {
    private const val PREFS = "hes_live_telemetry"
    private val HR_SERVICE_UUID = UUID.fromString("0000180d-0000-1000-8000-00805f9b34fb")
    private val HR_MEASUREMENT_UUID = UUID.fromString("00002a37-0000-1000-8000-00805f9b34fb")
    private val CCCD_UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    @Volatile var active = false
        private set

    private var appCtx: Context? = null
    private var sensorManager: SensorManager? = null
    private var gatt: BluetoothGatt? = null

    @Volatile private var stepsToday = 0
    @Volatile private var liveStepsAdded = 0
    @Volatile private var heartRate = 0.0
    @Volatile private var watchHeartRate = 0.0
    @Volatile private var lightLux = 0.0
    @Volatile private var accelMag = 9.8
    @Volatile private var activityState = "still"
    @Volatile private var lastStepMs = 0L
    @Volatile private var stepRateWindow = 0

    fun start(ctx: Context): Boolean {
        val c = ctx.applicationContext
        appCtx = c
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return false
        sensorManager = sm
        if (active) return true
        active = true
        liveStepsAdded = 0

        listOf(
            Sensor.TYPE_STEP_COUNTER,
            Sensor.TYPE_STEP_DETECTOR,
            Sensor.TYPE_HEART_RATE,
            Sensor.TYPE_ACCELEROMETER,
            Sensor.TYPE_LIGHT,
        ).forEach { type ->
            sm.getDefaultSensor(type)?.let { s ->
                sm.registerListener(this, s, SensorManager.SENSOR_DELAY_UI)
            }
        }
        tryConnectBleHeartRate(c)
        return true
    }

    fun stop() {
        active = false
        runCatching { sensorManager?.unregisterListener(this) }
        runCatching {
            gatt?.disconnect()
            gatt?.close()
        }
        gatt = null
    }

    fun read(ctx: Context): Map<String, Any?> {
        val c = ctx.applicationContext
        val wearables = connectedWearables(c)
        val bm = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = bm?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = bm?.getIntExtra(BatteryManager.EXTRA_SCALE, 100)?.coerceAtLeast(1) ?: 100
        val batteryPct = if (level >= 0) (level * 100 / scale) else -1
        val status = bm?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL

        // Fall back to "still" if no step detected in the last 4 seconds.
        val now = System.currentTimeMillis()
        val act = if (now - lastStepMs > 4000 && abs(accelMag - 9.8) < 1.2) "still" else activityState
        val bpm = if (watchHeartRate > 25) watchHeartRate else heartRate

        return mapOf(
            "active" to active,
            "steps" to (stepsToday + liveStepsAdded),
            "heartRate" to bpm,
            "watchHeartRate" to watchHeartRate,
            "activity" to act,
            "lightLux" to lightLux,
            "accelG" to (accelMag / 9.81),
            "battery" to batteryPct,
            "charging" to charging,
            "wearables" to wearables,
            "at" to now,
        )
    }

    override fun onSensorChanged(event: SensorEvent) {
        when (event.sensor.type) {
            Sensor.TYPE_STEP_COUNTER -> {
                val total = event.values.firstOrNull()?.toInt() ?: return
                val c = appCtx ?: return
                val prefs = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                val today = dayKey()
                val savedDay = prefs.getString("day", "")
                var base = prefs.getInt("base", -1)
                if (savedDay != today || base < 0 || total < base) {
                    base = total
                    prefs.edit().putString("day", today).putInt("base", base).apply()
                }
                stepsToday = (total - base).coerceAtLeast(0)
                liveStepsAdded = 0
            }
            Sensor.TYPE_STEP_DETECTOR -> {
                liveStepsAdded++
                val now = System.currentTimeMillis()
                val dt = now - lastStepMs
                lastStepMs = now
                activityState = if (dt in 150..420) "running" else "walking"
                stepRateWindow++
            }
            Sensor.TYPE_HEART_RATE -> {
                val v = event.values.firstOrNull()?.toDouble() ?: 0.0
                if (v > 25 && v < 240) heartRate = v
            }
            Sensor.TYPE_LIGHT -> {
                lightLux = event.values.firstOrNull()?.toDouble() ?: lightLux
            }
            Sensor.TYPE_ACCELEROMETER -> {
                val x = event.values[0]
                val y = event.values[1]
                val z = event.values[2]
                accelMag = sqrt((x * x + y * y + z * z).toDouble())
                val delta = abs(accelMag - 9.81)
                if (delta > 3.5) {
                    activityState = "running"
                    lastStepMs = System.currentTimeMillis()
                } else if (delta > 1.3 && activityState == "still") {
                    activityState = "walking"
                }
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun dayKey(): String {
        val cal = Calendar.getInstance()
        return "${cal.get(Calendar.YEAR)}-${cal.get(Calendar.MONTH) + 1}-${cal.get(Calendar.DAY_OF_MONTH)}"
    }

    private fun hasBtPermission(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
    }

    /** Lists paired/connected Samsung Watch, Wear OS, or BLE fitness devices when Bluetooth permission is granted. */
    @Suppress("MissingPermission")
    private fun connectedWearables(ctx: Context): List<String> {
        if (!hasBtPermission(ctx)) return emptyList()
        return runCatching {
            val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return emptyList()
            val out = LinkedHashSet<String>()
            // Currently connected GATT peripherals
            bm.getConnectedDevices(BluetoothProfile.GATT).forEach { d ->
                val name = d.name?.trim().orEmpty()
                if (name.isNotEmpty()) out.add(name)
            }
            // Bonded wearables (Galaxy Watch, Pixel Watch, Garmin, Polar, Fitbit, Mi Band, Amazfit, Ring)
            val adapter: BluetoothAdapter? = bm.adapter
            val watchRx = Regex("watch|galaxy|gear|garmin|polar|fitbit|band|amazfit|oura|ring|whoop|wear|hrm", RegexOption.IGNORE_CASE)
            adapter?.bondedDevices?.forEach { d ->
                val name = d.name?.trim().orEmpty()
                if (name.isNotEmpty() && watchRx.containsMatchIn(name)) out.add(name)
            }
            out.toList()
        }.getOrDefault(emptyList())
    }

    /** Subscribes to standard BLE GATT Heart Rate Service (0x180D) on any connected wearable that exposes it. */
    @Suppress("MissingPermission", "DEPRECATION")
    private fun tryConnectBleHeartRate(ctx: Context) {
        if (!hasBtPermission(ctx)) return
        runCatching {
            val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
            val dev = bm.getConnectedDevices(BluetoothProfile.GATT).firstOrNull() ?: return
            gatt = dev.connectGatt(ctx, false, object : BluetoothGattCallback() {
                override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                    if (newState == BluetoothProfile.STATE_CONNECTED) g.discoverServices()
                }
                override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                    val ch = g.getService(HR_SERVICE_UUID)?.getCharacteristic(HR_MEASUREMENT_UUID) ?: return
                    g.setCharacteristicNotification(ch, true)
                    ch.getDescriptor(CCCD_UUID)?.let { d ->
                        d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                        g.writeDescriptor(d)
                    }
                }
                override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic) {
                    if (ch.uuid != HR_MEASUREMENT_UUID) return
                    val v = ch.value ?: return
                    if (v.size < 2) return
                    val isUint16 = (v[0].toInt() and 0x01) != 0
                    val bpm = if (isUint16 && v.size >= 3) {
                        ((v[2].toInt() and 0xFF) shl 8) or (v[1].toInt() and 0xFF)
                    } else {
                        v[1].toInt() and 0xFF
                    }
                    if (bpm in 30..230) watchHeartRate = bpm.toDouble()
                }
            })
        }
    }
}
