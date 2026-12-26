package com.wearos.ancsbridge.tools

import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

/** What the wrist chose to see of the map: how near, where, and of which kind. Pure. */
data class MapLook(
    /** 1 is the usual view: more is nearer. */
    val zoom: Float = 1f,
    /** From the person to the middle of the view, in metres. */
    val east: Float = 0f, val north: Float = 0f,
    val satellite: Boolean = false
) {
    val moved get() = hypot(east, north) > 1f
    val changed get() = moved || zoom != 1f

    fun zoomed(by: Float) = copy(zoom = (zoom * by).coerceIn(MIN_ZOOM, MAX_ZOOM))

    /** The map follows the finger. [scale] in pixels per metre, [heading] is the direction that points up. */
    fun dragged(x: Float, y: Float, scale: Float, heading: Float): MapLook {
        val angle = Math.toRadians(heading.toDouble())
        val (c, s) = cos(angle).toFloat() to sin(angle).toFloat()
        val (right, up) = -x / scale to y / scale
        return copy(east = (east + right * c + up * s).coerceIn(-FAR, FAR), north = (north - right * s + up * c).coerceIn(-FAR, FAR))
    }

    /**
     * Untouched, the map shows the next seconds of the way, more metres the faster, and comes closer to a turn:
     * hands in gloves need not touch it.
     */
    fun byItself(guide: WatchGuide): MapLook {
        if (changed || !guide.fast || guide.arrived) return this
        val metres = (guide.speed * 10f).coerceIn(if (guide.toTurn < 200) 95f else 155f, 400f)
        // In steps, so that the map does not breathe with each change of speed
        return copy(zoom = listOf(1.6f, 1.25f, 1f, 0.8f, 0.6f, 0.45f).first { it <= 155f / metres + 0.01f || it == 0.45f })
    }

    /** For the button of the watch: usual, far, close, and usual again. */
    fun nextView() = centred().copy(zoom = when {
        !changed -> 0.4f
        zoom < 1f -> 2.2f
        else -> 1f
    })

    fun centred() = copy(zoom = 1f, east = 0f, north = 0f)

    /** The size of squares to ask for: 1 and 2 cover more each time, 3 is the closest. */
    val level get() = if (zoom >= 1.9f) 3 else if (zoom >= 0.78f) 0 else if (zoom >= 0.26f) 1 else 2

    /** GUIDE_VIEW payload. */
    fun payload(): ByteArray {
        val (x, y) = east.roundToInt() to north.roundToInt()
        return byteArrayOf((level + 1).toByte(), if (satellite) 1 else 0, x.toByte(), (x shr 8).toByte(), y.toByte(), (y shr 8).toByte())
    }

    companion object {
        const val MIN_ZOOM = 0.1f
        const val MAX_ZOOM = 5f
        private const val FAR = 30_000f
    }
}
