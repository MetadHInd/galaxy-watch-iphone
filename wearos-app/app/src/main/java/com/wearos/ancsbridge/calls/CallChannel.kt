package com.wearos.ancsbridge.calls

/**
 * When the hands-free channel between the watch and the iPhone is open: from the moment a call rings or is dialled
 * until it ends, and not a moment longer, for the battery. Pure: it is told the time and says what to do next.
 */
class CallChannel {

    enum class Link { CLOSED, MOVING, OPEN }
    enum class Do { OPEN, CLOSE }

    companion object {
        /** Longer than any ringing. */
        const val WITHOUT_CALL_MS = 75_000L
        /** A call may leave one state before it shows in the next. */
        const val AFTER_CALL_MS = 3_000L
        /** The iPhone takes up to six seconds; asking again sooner would only start over. */
        const val AGAIN_MS = 2_000L
        const val TRIES = 5
    }

    private var wantedUntil = 0L
    private var lastCall: Long? = null
    private var askedAt: Long? = null
    private var tries = 0
    private var left = false

    var active = false
        private set

    /** A call rings or is about to be dialled. */
    fun want(now: Long) {
        if (!active) { askedAt = null; tries = 0 }
        active = true
        lastCall = null
        left = false
        wantedUntil = now + WITHOUT_CALL_MS
    }

    /** Nothing rings any more. A call on the watch still keeps the channel. */
    fun release() { wantedUntil = 0 }

    /** Answered on the iPhone: with the channel open its sound could come to the watch. */
    fun leave() { left = true }

    /** The next step, if any. Asked again and again while [active]. */
    fun step(now: Long, link: Link, hasCall: Boolean): Do? {
        if (!active) return null
        if (hasCall) lastCall = now
        val needed = !left && (now < wantedUntil || lastCall.let { it != null && now - it < AFTER_CALL_MS })
        if (!needed) {
            active = false
            return if (link == Link.CLOSED) null else Do.CLOSE
        }
        // Once a call was here, its end is the end: the next one asks for itself
        if (lastCall != null) wantedUntil = 0
        if (link != Link.CLOSED || tries >= TRIES || askedAt.let { it != null && now - it < AGAIN_MS }) return null
        askedAt = now
        tries++
        return Do.OPEN
    }
}
