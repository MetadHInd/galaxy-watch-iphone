package com.wearos.ancsbridge.ble

/**
 * The slow search for the iPhone can go deaf, as when it starts right after Bluetooth comes on: it then never finds it,
 * not even next to it. This says when to start it again. The first time directly, which is quick but costs more. Pure.
 */
internal class SearchRenewal {
    private var renewed = 0

    /** Milliseconds a search may last before it starts again. */
    val wait: Long get() = WAITS_MS[renewed.coerceAtMost(WAITS_MS.lastIndex)]

    /** True to try directly this time, false for the slow search again. */
    fun renew(): Boolean = renewed++ == 0

    /** Linked, or Bluetooth comes on: from the start. */
    fun reset() { renewed = 0 }

    private companion object {
        val WAITS_MS = longArrayOf(20_000, 60_000, 2 * 60_000, 5 * 60_000, 10 * 60_000, 15 * 60_000)
    }
}
