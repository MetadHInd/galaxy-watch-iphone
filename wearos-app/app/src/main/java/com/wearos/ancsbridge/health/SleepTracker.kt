package com.wearos.ancsbridge.health

/**
 * Turns the watch's "asleep" and "awake" changes into sleep spans. Pure.
 *
 * The watch reports only whether the user sleeps, so a span carries no stage, and a gap
 * between two spans stays a gap. [asleepSince] is 0 while awake; it is stored so a night
 * survives a restart of the app.
 */
class SleepTracker(asleepSince: Long = 0L) {

    data class Span(val startMs: Long, val endMs: Long)

    companion object {
        /** Shorter spans are flickers of the detector. */
        const val MIN_SPAN_MS = 5 * 60_000L
        /** Longer ones mean the wake up was missed, so their end is unknown. */
        const val MAX_SPAN_MS = 16 * 60 * 60_000L
    }

    var asleepSince: Long = asleepSince
        private set

    fun onState(asleep: Boolean, at: Long): Span? {
        val since = asleepSince
        if (asleep) {
            if (since == 0L || at - since > MAX_SPAN_MS) asleepSince = at
            return null
        }
        if (since == 0L || at < since) return null
        asleepSince = 0L
        return if (at - since in MIN_SPAN_MS..MAX_SPAN_MS) Span(since, at) else null
    }
}
