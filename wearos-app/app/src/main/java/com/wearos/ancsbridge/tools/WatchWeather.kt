package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.pow
import kotlin.math.roundToInt

/** First byte of the iPhone's answer to INFO_ASK. */
enum class InfoStatus { READY, NOT_SET, NOT_ALLOWED, FAILED }

/** The iPhone's forecast. Temperatures arrive in Celsius; [fahrenheit] only changes how they read. Pure. */
data class WatchWeather(
    val at: Long, val place: String, val celsius: Double, val code: Int, val isDay: Boolean, val fahrenheit: Boolean,
    /** Metres of the ground, and the pressure there in hPa. */
    val elevation: Int, val groundPressure: Double,
    val hours: List<Hour>, val days: List<Day>
) {
    data class Hour(val hour: Int, val celsius: Int, val code: Int, val rain: Int)
    /** [weekday] 1 is Monday. */
    data class Day(val weekday: Int, val high: Int, val low: Int, val code: Int, val rain: Int)

    fun degrees(value: Double): String = "${(if (fahrenheit) value * 9 / 5 + 32 else value).roundToInt()}°"
    fun degrees(value: Int): String = degrees(value.toDouble())

    /** Metres above the sea for the pressure the watch feels, measured from the known ground. */
    fun altitude(pressure: Double): Int? {
        if (pressure !in 300.0..1100.0) return null
        val metres = elevation + ((groundPressure / pressure).pow(0.190263) - 1) * (celsius + 273.15) / 0.0065
        return metres.roundToInt().takeIf { it in -500..9000 }
    }

    /** A forecast this old no longer says how the sky is. */
    fun isOld(now: Long): Boolean = now - at > 6 * 3_600_000L

    companion object {
        private const val MAX_PLACE = 40

        /** WEATHER payload after its status byte. Null when a length does not match. */
        fun parse(payload: ByteArray): WatchWeather? = runCatching {
            val data = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
            if (data.get().toInt() != InfoStatus.READY.ordinal) return null
            fun byte() = data.get().toInt() and 0xFF
            val flags = byte()
            val at = (data.getInt().toLong() and 0xFFFF_FFFFL) * 1000
            val now = data.getShort() / 10.0
            val code = byte()
            val elevation = data.getShort().toInt()
            val ground = (data.getShort().toInt() and 0xFFFF) / 10.0
            val hours = List(byte().also { require(it <= 12) }) { Hour(byte().also { h -> require(h < 24) }, data.get().toInt(), byte(), byte()) }
            val days = List(byte().also { require(it <= 7) }) { Day(byte().also { d -> require(d in 1..7) }, data.get().toInt(), data.get().toInt(), byte(), byte()) }
            require(data.remaining() <= MAX_PLACE && ground in 300.0..1100.0)
            val place = String(ByteArray(data.remaining()).also(data::get), Charsets.UTF_8)
            WatchWeather(at, place, now, code, flags and 1 != 0, flags and 2 != 0, elevation, ground, hours, days)
        }.getOrNull()

        /** WMO weather codes. */
        fun title(code: Int): String = when (code) {
            0 -> "Clear"
            1 -> "Mostly clear"
            2 -> "Partly cloudy"
            45, 48 -> "Fog"
            in 51..57 -> "Drizzle"
            in 61..67 -> "Rain"
            in 80..82 -> "Showers"
            in 71..77, 85, 86 -> "Snow"
            in 95..99 -> "Storm"
            else -> "Cloudy"
        }
    }
}

/** One line of the iPhone's calendar. */
data class AgendaItem(val kind: Kind, val title: String, val start: Long) {
    enum class Kind { EVENT, ALL_DAY, REMINDER }

    companion object {
        private const val MAX_ITEMS = 10
        private const val MAX_TITLE = 40

        /** AGENDA payload after its status byte. Null when a length does not match. */
        fun parse(payload: ByteArray): List<AgendaItem>? = runCatching {
            val data = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
            if (data.get().toInt() != InfoStatus.READY.ordinal) return null
            val items = List(data.get().toInt().also { require(it in 0..MAX_ITEMS) }) {
                val kind = Kind.entries[data.get().toInt()]
                val start = (data.getInt().toLong() and 0xFFFF_FFFFL) * 1000
                val size = data.get().toInt().also { size -> require(size in 0..MAX_TITLE) }
                AgendaItem(kind, String(ByteArray(size).also(data::get), Charsets.UTF_8), start)
            }
            require(!data.hasRemaining())
            items
        }.getOrNull()
    }
}
