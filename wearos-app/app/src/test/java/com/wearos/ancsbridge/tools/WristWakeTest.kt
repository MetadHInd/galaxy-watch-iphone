package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class WristWakeTest {
    private class Fake(on: Boolean?, val allowed: Boolean = true, val hidden: Boolean = false) : WristWake.Watch {
        val steps = mutableListOf<String>()
        var on = on
            private set
        override var raiseToWake: Boolean?
            get() = on.takeUnless { hidden }
            set(value) { steps += "wake $value"; if (allowed) on = value }
        override var owed = false
            set(value) { steps += "owed $value"; field = value }
    }

    @Test fun `rests once during the trip and comes back at the end`() {
        val watch = Fake(true)
        val wrist = WristWake(watch)
        repeat(3) { wrist.rest() }
        assertEquals("noted before it is turned off", listOf("owed true", "wake false"), watch.steps)
        wrist.putBack()
        wrist.putBack()
        assertEquals(true, watch.raiseToWake)
        assertFalse(watch.owed)
    }

    @Test fun `an app that died during the trip puts it back when it starts`() {
        val watch = Fake(true)
        WristWake(watch).rest()
        WristWake(watch).putBack()
        assertEquals(true, watch.raiseToWake)
    }

    @Test fun `what the person had or chose stays`() {
        val off = Fake(false)
        WristWake(off).run { rest(); putBack() }
        assertEquals(false, off.raiseToWake)
        val changed = Fake(true)
        val wrist = WristWake(changed)
        wrist.rest()
        changed.raiseToWake = true
        wrist.rest()
        assertEquals("turned on by hand in the middle", true, changed.raiseToWake)
        wrist.putBack()
        assertEquals(true, changed.raiseToWake)
    }

    @Test fun `a watch that hides the setting still rests and comes back`() {
        val watch = Fake(true, hidden = true)
        val wrist = WristWake(watch)
        repeat(3) { wrist.rest() }
        assertEquals(false, watch.on)
        assertEquals("only once", 2, watch.steps.size)
        wrist.putBack()
        assertEquals(true, watch.on)
    }

    @Test fun `without the permission nothing breaks`() {
        val denied = Fake(true, allowed = false)
        WristWake(denied).run { rest(); putBack() }
        assertEquals(true, denied.raiseToWake)
        assertFalse(denied.owed)
    }
}
