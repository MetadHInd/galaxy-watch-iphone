package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.hypot
import kotlin.math.roundToInt

/** One moment of a trip, as the iPhone's location sees it. The watch needs no GPS. Pure. */
data class WatchGuide(
    val turn: Turn, val text: String, val toTurn: Long, val left: Long, val seconds: Long,
    /** Direction of the path here, in degrees from north. */
    val heading: Int,
    /** The path ahead: metres east and north from here. */
    val ahead: List<Pair<Int, Int>>,
    val arrived: Boolean, val rerouting: Boolean, val imperial: Boolean,
    /** A square of streets around here. Null until the iPhone has drawn it. */
    val tile: Tile? = null,
    /** Metres a second. */
    val speed: Int = 0,
    /** The iPhone decides, by distance and speed, when a turn is near and when it is time. */
    val near: Boolean = arrived, val close: Boolean = arrived
) {
    /** Its middle in metres east and north from here, the metres on each side, and where its upper side looks. */
    data class Tile(val key: Long, val east: Int, val north: Int, val span: Int, val heading: Int = 0)

    enum class Turn { STRAIGHT, SLIGHT_LEFT, LEFT, SHARP_LEFT, U_TURN, SLIGHT_RIGHT, RIGHT, SHARP_RIGHT, ARRIVE }

    fun distance(metres: Long): String = when {
        imperial && metres < 300 -> "${(metres * 3.28084 / 10).roundToInt() * 10} ft"
        imperial -> String.format(Locale.US, "%.1f mi", metres / 1609.34)
        metres < 1000 -> "${if (metres < 100) metres else metres / 10 * 10} m"
        else -> String.format(Locale.US, if (metres < 10_000) "%.1f km" else "%.0f km", metres / 1000.0)
    }

    /** Only the street, when the arrow already says the rest. */
    val street: String get() = if (turn == Turn.STRAIGHT || turn == Turn.ARRIVE) text else STREET.find(text)?.groupValues?.get(1) ?: text

    /** The part of the path between two distances from here, in metres east and north. Empty when it is beyond what was sent. */
    fun stretch(from: Double, to: Double): List<Pair<Double, Double>> {
        val part = ArrayList<Pair<Double, Double>>()
        var start = 0.0
        for ((a, b) in ahead.drop(1).zipWithNext()) {
            val (x, y) = (b.first - a.first).toDouble() to (b.second - a.second).toDouble()
            val size = hypot(x, y)
            if (size > 0 && start + size >= from && start <= to) {
                fun at(t: Double) = a.first + x * t to a.second + y * t
                if (part.isEmpty()) part += at(((from - start) / size).coerceIn(0.0, 1.0))
                part += at(((to - start) / size).coerceIn(0.0, 1.0))
            }
            start += size
        }
        return if (start < to) emptyList() else part
    }

    fun time(): String = ((seconds + 59) / 60).let { if (it < 60) "$it min" else "${it / 60} h ${it % 60} min" }

    /** In a vehicle. */
    val fast get() = seconds > 0 && left / seconds >= 4

    companion object {
        private val STREET = Regex("^(?:Turn|Make|Bear|Gira|Haz|Dobla) .*?(?:onto|hacia|en|por) (.+)$")
        private const val MAX_POINTS = 80
        private const val MAX_TEXT = 80

        /** GUIDE payload. Null when a length does not match. */
        fun parse(payload: ByteArray): WatchGuide? = runCatching {
            val data = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
            val flags = data.get().toInt()
            val turn = Turn.entries[data.get().toInt()]
            fun number() = data.getInt().toLong() and 0xFFFF_FFFFL
            val (toTurn, left, seconds) = listOf(number(), number(), number())
            val heading = data.getShort().toInt().also { require(it in 0..360) }
            val tile = Tile(number(), data.getShort().toInt(), data.getShort().toInt(), data.getShort().toInt(), data.getShort().toInt())
                .takeIf { it.key != 0L && it.span in 100..5_000 && it.heading in 0..360 }
            val speed = data.get().toInt() and 0xFF
            val ahead = List(data.get().toInt().also { require(it in 0..MAX_POINTS) }) { data.getShort().toInt() to data.getShort().toInt() }
            require(data.remaining() <= MAX_TEXT)
            val text = String(ByteArray(data.remaining()).also(data::get), Charsets.UTF_8)
            WatchGuide(turn, text, toTurn, left, seconds, heading, ahead, flags and 1 != 0, flags and 2 != 0, flags and 4 != 0, tile, speed,
                near = flags and 9 != 0, close = flags and 17 != 0)
        }.getOrNull()
    }
}

/** The moments of a turn, once each: it comes, it is now, or the end. Pure. */
class TurnBuzz {
    enum class Kind { SOON, NOW, ARRIVED }

    companion object {
        /**
         * Milliseconds still and buzzing, in turns: one is right, two are left, and three short ones are the end. Once for each and nothing else,
         * so that turns in a row do not become a nuisance. A little longer in a vehicle, where an engine hides it. Null is silence.
         */
        fun pattern(kind: Kind, turn: WatchGuide.Turn, fast: Boolean): LongArray? {
            val buzz = if (fast) 320L else 200L
            if (kind == Kind.ARRIVED) return longArrayOf(0, 150, 100, 150, 100, 150)
            return if (kind != Kind.NOW) null else when (turn) {
                WatchGuide.Turn.SLIGHT_RIGHT, WatchGuide.Turn.RIGHT, WatchGuide.Turn.SHARP_RIGHT -> longArrayOf(0, buzz)
                WatchGuide.Turn.SLIGHT_LEFT, WatchGuide.Turn.LEFT, WatchGuide.Turn.SHARP_LEFT, WatchGuide.Turn.U_TURN -> longArrayOf(0, buzz, 180, buzz)
                else -> null
            }
        }
    }

    private var text = ""
    private var toTurn = 0L
    private var felt: Kind? = null

    fun next(guide: WatchGuide): Kind? {
        // The distance jumps up when a turn is behind, even if the next one reads the same. A shaky GPS moves it far less
        if (guide.text != text || guide.toTurn > toTurn + 100) felt = null
        text = guide.text
        toTurn = guide.toTurn
        val kind = when {
            guide.arrived -> Kind.ARRIVED
            guide.close -> Kind.NOW
            guide.near -> Kind.SOON
            else -> return null
        }
        if (felt?.let { it >= kind } == true) return null
        felt = kind
        return kind
    }
}
