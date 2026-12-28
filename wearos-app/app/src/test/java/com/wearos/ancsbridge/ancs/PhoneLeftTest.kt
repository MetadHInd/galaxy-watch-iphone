package com.wearos.ancsbridge.ancs

import org.junit.Assert.*
import org.junit.Test

class PhoneLeftTest {
    private val left = PhoneLeft()
    private fun due(wanted: Boolean = true, onPurpose: Boolean = false, bluetooth: Boolean = true, charging: Boolean = false, quiet: Boolean = false) =
        left.isDue(wanted, onPurpose, bluetooth, charging, quiet)

    @Test fun `tells once in each loss`() {
        left.onLink(true)
        assertTrue(left.onLink(false))
        assertFalse("the search goes on, it is the same loss", left.onLink(false))
        assertTrue(due())
        assertFalse(due())
        left.onLink(true)
        assertFalse("found again", due())
        assertTrue(left.onLink(false))
        assertTrue(due())
    }

    @Test fun `a start without the iPhone is not a loss`() {
        assertFalse(left.onLink(false))
        assertFalse(due())
    }

    @Test fun `silent when there is a reason`() {
        fun lost() { left.onLink(true); left.onLink(false) }
        lost(); assertFalse("off in settings", due(wanted = false))
        lost(); assertFalse("disconnected by hand", due(onPurpose = true))
        lost(); assertFalse("Bluetooth off", due(bluetooth = false))
        lost(); assertFalse("on the charger", due(charging = true))
        lost(); assertFalse("quiet hours", due(quiet = true))
        assertFalse("and not later either", due())
    }
}
