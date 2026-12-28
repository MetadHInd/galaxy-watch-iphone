package com.wearos.ancsbridge.ancs

import org.junit.Assert.*
import org.junit.Test

class ChatPaceTest {
    private val pace = ChatPace()

    @Test fun `one alert a minute in each chat`() {
        assertTrue(pace.alerts(1, 0))
        assertFalse(pace.alerts(1, 5_000))
        assertTrue("another chat", pace.alerts(2, 6_000))
        assertFalse(pace.alerts(1, 59_999))
        assertTrue(pace.alerts(1, 60_000))
        assertFalse(pace.alerts(1, 61_000))
    }

    @Test fun `the quiet ones do not push the next alert away`() {
        pace.alerts(1, 0)
        for (second in 1..59) pace.alerts(1, second * 1000L)
        assertTrue(pace.alerts(1, 60_000))
    }

    @Test fun `a chat whose card left alerts again`() {
        pace.alerts(1, 0)
        pace.forget(1)
        assertTrue(pace.alerts(1, 1_000))
        pace.clear()
        assertTrue(pace.alerts(1, 2_000))
    }
}
