package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt

/** The figures of a forecast beyond the temperature. Null is what the iPhone did not know. Pure. */
data class WeatherDetails(
    /** The forecast these belong to. */
    val at: Long, val miles: Boolean,
    val feels: Double?, val humidity: Int?, val dew: Double?,
    /** km/h, and the degrees the wind comes from. */
    val wind: Double?, val gusts: Double?, val windFrom: Int?,
    val uv: Double?, val uvMax: Double?,
    /** Metres. */
    val visibility: Int?,
    /** hPa at sea level. */
    val seaLevel: Double?,
    /** Millimetres in the last and in the next 24 hours. */
    val rainPast: Double?, val rainNext: Double?,
    /** Minutes of the day. */
    val sunrise: Int?, val sunset: Int?,
    /** 0 new, 0.5 full, towards 1 new again. */
    val moon: Double,
    /** US index. */
    val air: Int?
) {
    /** Lit part of the moon in percent. */
    val moonLight: Int get() = ((1 - cos(2 * PI * moon)) * 50).roundToInt()
    val moonTitle: String get() = MOONS[(moon * 8).roundToInt() % 8]

    fun speed(kmh: Double): String = if (miles) "${(kmh / 1.609344).roundToInt()} mph" else "${kmh.roundToInt()} km/h"
    fun distance(metres: Int): String {
        val value = metres / if (miles) 1609.344 else 1000.0
        return (if (value < 10) "%.1f" else "%.0f").format(value) + if (miles) " mi" else " km"
    }
    fun rain(millimetres: Double): String = when {
        miles -> "%.2f in".format(millimetres / 25.4)
        millimetres in 0.05..9.95 -> "%.1f mm".format(millimetres)
        else -> "${millimetres.roundToInt()} mm"
    }

    companion object {
        const val SIZE = 33
        private val MOONS = listOf("New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent")

        /** WEATHER_MORE payload. Null when its size or a figure makes no sense. */
        fun parse(payload: ByteArray): WeatherDetails? {
            if (payload.size != SIZE) return null
            val data = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
            fun u8() = (data.get().toInt() and 0xFF).takeIf { it != 0xFF }
            fun u16() = (data.getShort().toInt() and 0xFFFF).takeIf { it != 0xFFFF }
            fun i16() = data.getShort().toInt().takeIf { it != Short.MIN_VALUE.toInt() }
            val at = (data.getInt().toLong() and 0xFFFF_FFFFL) * 1000
            return WeatherDetails(
                at, u8() == 1, i16()?.div(10.0), u8(), i16()?.div(10.0), u16()?.div(10.0), u16()?.div(10.0), u16(),
                u8()?.div(10.0), u8()?.div(10.0), u16()?.times(10), u16()?.div(10.0), u16()?.div(10.0), u16()?.div(10.0),
                u16(), u16(), (data.get().toInt() and 0xFF) / 256.0, u16()
            ).takeIf {
                (it.humidity ?: 0) <= 100 && (it.windFrom ?: 0) < 360 && (it.sunrise ?: 0) < 1440 && (it.sunset ?: 0) < 1440
            }
        }

        fun uv(index: Double): String = when (index.roundToInt()) {
            in 0..2 -> "Low"
            in 3..5 -> "Moderate"
            in 6..7 -> "High"
            in 8..10 -> "Very high"
            else -> "Extreme"
        }

        fun air(index: Int): String = when {
            index <= 50 -> "Good"
            index <= 100 -> "Moderate"
            index <= 150 -> "Bad if sensitive"
            index <= 200 -> "Unhealthy"
            index <= 300 -> "Very unhealthy"
            else -> "Hazardous"
        }

        fun wind(from: Int): String = listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")[(from * 2 + 45) / 90 % 8]

        /** hPa in three hours. */
        fun trend(change: Double): String = if (change >= 1) "Rising" else if (change <= -1) "Falling" else "Steady"
    }
}
