package com.wearos.ancsbridge.tools

import kotlin.math.abs
import kotlin.math.roundToInt

/** What the barometer said in the last hours, to know where the weather goes. In memory only. Pure. */
class PressureLog {
    private data class Reading(val at: Long, val pressure: Double)
    private val readings = ArrayDeque<Reading>()

    val last: Double? get() = readings.lastOrNull()?.pressure

    /** [now] in milliseconds since the watch started, so a change of the clock does not matter. */
    fun isDue(now: Long): Boolean = readings.lastOrNull()?.let { now - it.at >= EVERY_MS } ?: true

    fun add(now: Long, pressure: Double) {
        if (pressure !in 300.0..1100.0) return
        // Several looks in a few minutes are one reading
        if (readings.size > 1 && now - readings[readings.size - 2].at < CLOSE_MS) readings.removeLast()
        readings.addLast(Reading(now, pressure))
        while (now - readings.first().at > KEEP_MS) readings.removeFirst()
    }

    /**
     * hPa in three hours, or null before two hours of measures.
     * The weather moves slowly: a quick step is a hill or a lift, and it is left out.
     */
    fun change(): Double? {
        var time = 0L
        var moved = 0.0
        readings.zipWithNext { before, after ->
            val hours = (after.at - before.at) / 3_600_000.0
            val step = after.pressure - before.pressure
            if (abs(step) <= 0.3 + hours * MOST_PER_HOUR) { time += after.at - before.at; moved += step }
        }
        return if (time < ENOUGH_MS) null else moved * 3 * 3_600_000 / time
    }

    /** PRESSURE payload: tenths of hPa, u16 and i16. The lowest number is an unknown change. */
    fun payload(): ByteArray? {
        val now = ((last ?: return null) * 10).roundToInt()
        val change = change()?.let { (it * 10).roundToInt().coerceIn(-300, 300) } ?: Short.MIN_VALUE.toInt()
        return byteArrayOf(now.toByte(), (now shr 8).toByte(), change.toByte(), (change shr 8).toByte())
    }

    companion object {
        const val EVERY_MS = 30 * 60_000L
        private const val CLOSE_MS = 10 * 60_000L
        private const val KEEP_MS = 3 * 3_600_000L + 15 * 60_000L
        private const val ENOUGH_MS = 2 * 3_600_000L
        private const val MOST_PER_HOUR = 2.0
    }
}
