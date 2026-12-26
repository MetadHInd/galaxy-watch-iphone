package com.wearos.ancsbridge.calls

import com.wearos.ancsbridge.calls.CallChannel.Do
import com.wearos.ancsbridge.calls.CallChannel.Link
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CallChannelTest {

    private val channel = CallChannel()

    @Test fun `closed until a call needs it`() {
        assertNull(channel.step(0, Link.CLOSED, hasCall = false))
        channel.want(1_000)
        assertEquals(Do.OPEN, channel.step(1_000, Link.CLOSED, hasCall = false))
        assertNull("still opening", channel.step(1_500, Link.MOVING, hasCall = false))
        assertNull(channel.step(4_000, Link.OPEN, hasCall = false))
    }

    @Test fun `stays for the whole call and closes after it`() {
        channel.want(0)
        channel.step(0, Link.CLOSED, false)
        for (now in 5_000L..600_000L step 1_000) assertNull(channel.step(now, Link.OPEN, hasCall = true))
        assertNull("a moment between two states", channel.step(602_000, Link.OPEN, false))
        assertEquals(Do.CLOSE, channel.step(603_000, Link.OPEN, false))
        assertFalse(channel.active)
        assertNull(channel.step(604_000, Link.OPEN, false))
    }

    @Test fun `a call that stops ringing closes it at once`() {
        channel.want(0)
        channel.step(0, Link.CLOSED, false)
        channel.release()
        assertEquals("also halfway", Do.CLOSE, channel.step(1_000, Link.MOVING, false))
    }

    @Test fun `a short call does not leave it open for the rest of the minute`() {
        channel.want(0)
        channel.step(0, Link.CLOSED, false)
        channel.step(4_000, Link.OPEN, hasCall = true)
        assertEquals(Do.CLOSE, channel.step(7_000, Link.OPEN, false))
    }

    @Test fun `asks again when it drops, not forever`() {
        channel.want(0)
        var asked = 0
        for (now in 0L..60_000L step 500) if (channel.step(now, Link.CLOSED, false) == Do.OPEN) asked++
        assertEquals(CallChannel.TRIES, asked)
    }

    @Test fun `nothing comes and it gives up`() {
        channel.want(0)
        channel.step(0, Link.CLOSED, false)
        assertNull(channel.step(74_000, Link.OPEN, false))
        assertEquals(Do.CLOSE, channel.step(75_000, Link.OPEN, false))
    }

    @Test fun `answered on the iPhone, its sound stays there`() {
        channel.want(0)
        channel.step(4_000, Link.OPEN, hasCall = true)
        channel.leave()
        assertEquals(Do.CLOSE, channel.step(5_000, Link.OPEN, hasCall = true))
        channel.want(9_000)
        assertEquals("the next call may come to the watch", Do.OPEN, channel.step(9_000, Link.CLOSED, false))
    }

    @Test fun `someone else rings just after a call`() {
        channel.want(0)
        channel.step(1_000, Link.OPEN, hasCall = true)
        channel.want(3_000)
        assertNull("not closed under the new call", channel.step(6_000, Link.OPEN, false))
    }

    @Test fun `another call starts over`() {
        channel.want(0)
        repeat(20) { channel.step(it * 2_000L, Link.CLOSED, false) }
        channel.release()
        channel.step(50_000, Link.CLOSED, false)
        channel.want(60_000)
        assertTrue(channel.active)
        assertEquals(Do.OPEN, channel.step(60_000, Link.CLOSED, false))
    }
}
