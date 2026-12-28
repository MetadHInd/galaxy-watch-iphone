package com.wearos.ancsbridge.health

/**
 * Checks the steps received against the watch's own total for the day. Steps walked while this app
 * was not listening (a restart, an update) never arrive as intervals: the total gives them back.
 *
 * Only the first total after listening again counts, so that intervals on their way are never
 * credited twice. Confined to the collector's serial consumer. Pure.
 */
internal class StepsLedger {
    /** [until] ends the last credit: later intervals from before it are already in. */
    data class State(val day: Long, val counted: Long, val last: Long, val until: Long)

    private var state: State? = null
    private var mayMiss = true

    fun restore(saved: State) { state = saved }
    fun snapshot(): State? = state

    /** Listening again after a pause. */
    fun resumed() { mayMiss = true }

    /** Steps of one interval that are really new. */
    fun interval(steps: Long, start: Long, end: Long, day: Long): Long {
        val now = on(day) ?: return steps
        val fresh = when {
            steps <= 0 || end <= now.until -> 0
            start >= now.until -> steps
            else -> steps * (end - now.until) / (end - start)
        }
        state = now.copy(counted = now.counted + fresh, last = maxOf(now.last, end))
        return fresh
    }

    /** The watch's total of the day. What was missed, from the last known moment, or null. */
    fun total(total: Long, at: Long, day: Long, dayStart: Long): DailyCounter.Delta? {
        val before = state
        if (before == null) {
            // The very first time nobody knows what was already sent
            state = State(day, total, at, 0)
            mayMiss = false
            return null
        }
        val now = on(day) ?: return null
        if (!mayMiss) return null
        mayMiss = false
        val missed = total - now.counted
        val from = maxOf(now.last, dayStart)
        if (missed <= 0 || at <= from) return null
        state = now.copy(counted = total, last = at, until = at)
        return DailyCounter.Delta(missed, from, at)
    }

    /** Null for a day that is over, or before the first total. */
    private fun on(day: Long): State? {
        val now = state ?: return null
        if (day < now.day) return null
        if (day > now.day) state = State(day, 0, now.last, now.until)
        return state
    }
}
