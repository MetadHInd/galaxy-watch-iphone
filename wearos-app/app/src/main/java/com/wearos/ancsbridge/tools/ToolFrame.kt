package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** B7 fits the minimum ATT payload, except the address book, the forecast and the calendar, sized to the link. */
data class ToolFrame(val op: Int, val id: Long, val payload: ByteArray = byteArrayOf()) {
    fun encode(): ByteArray {
        require(valid())
        return ByteBuffer.allocate(6 + payload.size).order(ByteOrder.LITTLE_ENDIAN)
            .put(1).put(op.toByte()).putInt(id.toInt()).put(payload).array()
    }

    private fun valid(): Boolean = id in 1..0xffff_ffffL && when (op) {
        1, 5, 6, 7, 8, 10, 126, 20, 21, 34 -> payload.isEmpty()
        2 -> payload.size == 1 && payload[0].toInt() in 0..31
        3 -> payload.size == 1 && payload[0].toInt() in 0..4
        4 -> payload.size == 2 && payload[0].toInt() in listOf(0, 3, 10) && payload[1].toInt() in listOf(1, 3)
        9 -> payload.size in 3..14 && payload[1].toInt() in 1..16 && payload[0].toInt() in 0 until payload[1].toInt()
        // Optional camera extras: flags [0..31], maxZoom [1..5], zoom [1..maxZoom].
        16 -> payload.size == 3 && payload[0].toInt() in 0..31 &&
            payload[1].toInt() in 1..5 && payload[2].toInt() in 1..payload[1].toInt()
        17 -> payload.size == 1 && payload[0].toInt() in 0..10
        18 -> payload.size == 1 && payload[0].toInt() in 1..5
        19 -> payload.size == 1 && payload[0].toInt() in 0..1
        35 -> payload.size in listOf(1, 6) && payload[0].toInt() in 0..4
        22 -> payload.size == 8
        23 -> payload.size in 3..MAX_SIZE - 6
        24 -> Route.parse(payload) != null
        25, 26, 30 -> payload.size == 2
        27 -> payload.size == 1 && payload[0].toInt() in 1..2
        28, 29 -> payload.size in 1..MAX_SIZE - 6
        31, 36 -> payload.size == 4
        32, 37 -> payload.size in 6..MAX_SIZE - 6
        38 -> payload.size == 3 && payload[0].toInt() in 0..2
        33 -> payload.size in 30..MAX_SIZE - 6
        39 -> payload.isEmpty() || payload.size == 4
        41 -> payload.isEmpty() || payload.size == 1 && payload[0].toInt() in 0..1
        40 -> payload.size == WeatherDetails.SIZE
        42 -> payload.size in 12..MAX_SIZE - 6
        43 -> payload.size in 6..MAX_SIZE - 6
        44 -> payload.size == 2
        45 -> payload.size == 10 && payload[1].toInt() in 0..1
        46 -> payload.size in 6..MAX_SIZE - 6
        47 -> payload.size == 5
        else -> false
    }

    companion object {
        private val LONG = listOf(23, 28, 29, 32, 33, 37, 40, 42, 43, 46)
        private const val MAX_SIZE = 512

        fun decode(data: ByteArray): ToolFrame? {
            if (data.size < 6 || data[0].toInt() != 1) return null
            if (data.size > if (data[1].toInt() in LONG) MAX_SIZE else 20) return null
            val id = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).getInt(2).toLong() and 0xffff_ffffL
            return ToolFrame(data[1].toInt(), id, data.copyOfRange(6, data.size)).takeIf { it.valid() }
        }
    }
}
