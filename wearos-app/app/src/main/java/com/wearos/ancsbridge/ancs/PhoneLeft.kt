package com.wearos.ancsbridge.ancs

/** Whether to say that the iPhone stayed behind: once in each loss of the link. Main thread. Pure. */
internal class PhoneLeft {
    private var linked = false
    private var waiting = false

    /** True when a link that existed was lost just now: time to start the wait. */
    fun onLink(connected: Boolean): Boolean {
        val lost = linked && !connected
        linked = connected
        if (connected) waiting = false else if (lost) waiting = true
        return lost
    }

    /** At the end of the wait. Whatever the answer, this loss is over. */
    fun isDue(wanted: Boolean, onPurpose: Boolean, bluetoothOn: Boolean, charging: Boolean, quiet: Boolean): Boolean {
        val still = waiting
        waiting = false
        return still && wanted && !onPurpose && bluetoothOn && !charging && !quiet
    }

    companion object { const val WAIT_MS = 2 * 60_000L }
}
