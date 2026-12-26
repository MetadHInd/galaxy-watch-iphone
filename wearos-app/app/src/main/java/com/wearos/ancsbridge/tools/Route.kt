package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

/** A destination picked on the iPhone (B7 opcode 24): mode u8, latitude i32 and longitude i32 in 1e-7 degrees. */
data class Route(val mode: Mode, val latitudeE7: Int, val longitudeE7: Int) {

    enum class Mode(val letter: Char) { DRIVE('d'), WALK('w'), BICYCLE('b') }

    /** Google Maps computes the way itself, from where the watch is. */
    fun navigationUri(): String =
        String.format(Locale.US, "google.navigation:q=%.7f,%.7f&mode=%c", latitudeE7 / 1e7, longitudeE7 / 1e7, mode.letter)

    companion object {
        const val SIZE = 9
        private const val MAX_LATITUDE = 900_000_000
        private const val MAX_LONGITUDE = 1_800_000_000

        fun parse(payload: ByteArray): Route? {
            if (payload.size != SIZE) return null
            val data = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
            val mode = Mode.entries.getOrNull(data.get().toInt()) ?: return null
            val latitude = data.int
            val longitude = data.int
            if (latitude !in -MAX_LATITUDE..MAX_LATITUDE || longitude !in -MAX_LONGITUDE..MAX_LONGITUDE) return null
            return Route(mode, latitude, longitude)
        }
    }
}
