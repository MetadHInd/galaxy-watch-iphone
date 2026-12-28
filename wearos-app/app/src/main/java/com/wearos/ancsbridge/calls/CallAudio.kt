package com.wearos.ancsbridge.calls

/**
 * Where the sound of a call belongs. Headphones on the iPhone win over the watch: the call has to be answered
 * on the iPhone, and the hands-free channel stays closed so that it does not take the sound to the watch.
 * The iPhone is asked once for each call that rings. Pure: with no answer the watch takes the call, as always.
 */
class CallAudio(private val ask: () -> Boolean) {

    companion object {
        /** The channel takes the iPhone seconds to open: this wait does not show. */
        const val WAIT_MS = 700L
    }

    private var asked = false
    private var answer: Boolean? = null
    private var answeredThere = false

    /** A call rings. */
    fun rings() {
        answer = null
        answeredThere = false
        asked = ask()
    }

    /** What the iPhone says, also when it comes late. True when the call has to leave the watch. */
    fun heard(headphones: Boolean): Boolean {
        if (!asked) return false
        answer = headphones
        return headphones
    }

    /** Somebody answered on the iPhone itself. */
    fun answeredOnPhone() { answeredThere = true }

    /** Whether it is worth waiting for the iPhone. */
    val waiting: Boolean get() = asked && answer == null && !answeredThere

    val staysOnPhone: Boolean get() = answer == true || answeredThere
}
