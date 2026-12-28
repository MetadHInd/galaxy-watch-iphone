package com.wearos.ancsbridge.ancs

/** One alert a minute in each chat, for groups that write without a pause. Main thread. Pure. */
internal class ChatPace {
    private val alerted = mutableMapOf<Int, Long>()

    /** [now] in milliseconds since the watch started. True when this message should alert, and it counts as alerted. */
    fun alerts(card: Int, now: Long): Boolean {
        val last = alerted[card]
        if (last != null && now - last < EVERY_MS) return false
        alerted[card] = now
        return true
    }

    /** Its card left the watch: the next message is news again. */
    fun forget(card: Int) { alerted.remove(card) }

    fun clear() = alerted.clear()

    private companion object { const val EVERY_MS = 60_000L }
}
