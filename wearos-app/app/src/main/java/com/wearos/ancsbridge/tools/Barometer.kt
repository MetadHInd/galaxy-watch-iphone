package com.wearos.ancsbridge.tools

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager

/** The watch's pressure sensor, on only while someone looks. */
class Barometer(context: Context) {
    private val manager = context.getSystemService(SensorManager::class.java)
    private val sensor: Sensor? = manager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
    private var listener: SensorEventListener? = null

    val present: Boolean get() = sensor != null

    /** Calls back on the main thread with hPa, smoothed so the altitude does not dance. */
    fun start(read: (Double) -> Unit) {
        val sensor = sensor ?: return
        stop()
        listener = object : SensorEventListener {
            private var smooth: Double? = null
            override fun onSensorChanged(event: SensorEvent) {
                val value = event.values[0].toDouble()
                if (value !in 300.0..1100.0) return
                val next = smooth?.let { it + (value - it) * 0.2 } ?: value
                smooth = next
                read(next)
            }
            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
        }.also { manager?.registerListener(it, sensor, SensorManager.SENSOR_DELAY_NORMAL) }
    }

    /** One reading of two seconds, with the watch kept awake only for it. Nothing when it does not answer. */
    fun once(context: Context, read: (Double) -> Unit) {
        if (!present) return
        val awake = context.getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "wearbridge:barometer")?.apply { acquire(2 * ONCE_MS) }
        var last: Double? = null
        start { last = it }
        Handler(Looper.getMainLooper()).postDelayed({
            stop()
            last?.let(read)
            if (awake?.isHeld == true) awake.release()
        }, ONCE_MS)
    }

    fun stop() {
        listener?.let { manager?.unregisterListener(it) }
        listener = null
    }

    private companion object { const val ONCE_MS = 2_000L }
}
