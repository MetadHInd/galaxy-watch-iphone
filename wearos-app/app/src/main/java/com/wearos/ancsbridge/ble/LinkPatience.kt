package com.wearos.ancsbridge.ble

/** When to ask for a link that bears a longer silence. The iPhone may insist, so each time waits longer. Pure. */
internal class LinkPatience {
    private var asked = 0

    /** Milliseconds to wait before asking, or null when the link is fine. [timeout] in units of 10 ms. */
    fun onUpdate(timeout: Int): Long? {
        if (timeout >= ENOUGH) return null
        val wait = (FIRST_MS shl asked.coerceAtMost(MAX_DOUBLINGS))
        asked++
        return wait
    }

    fun reset() { asked = 0 }

    companion object {
        const val ENOUGH = 400
        const val FIRST_MS = 500L
        const val MAX_DOUBLINGS = 7
    }
}
