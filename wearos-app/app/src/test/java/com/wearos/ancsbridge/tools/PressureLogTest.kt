package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class PressureLogTest {
    private val minute = 60_000L

    private fun log(vararg readings: Pair<Int, Double>) = PressureLog().apply { readings.forEach { (at, value) -> add(at * minute, value) } }

    @Test fun `a reading every half hour`() {
        val log = PressureLog()
        assertTrue(log.isDue(0))
        log.add(0, 757.0)
        assertFalse(log.isDue(29 * minute))
        assertTrue(log.isDue(30 * minute))
    }

    @Test fun `the trend needs two hours and is told per three`() {
        assertNull(log(0 to 757.0, 60 to 756.0).change())
        assertEquals(-3.0, log(0 to 757.0, 60 to 756.0, 120 to 755.0).change()!!, 0.001)
        assertEquals(0.0, log(0 to 757.0, 60 to 757.5, 120 to 757.0).change()!!, 0.001)
        assertNull(PressureLog().change())
    }

    @Test fun `a hill is not the weather`() {
        // Forty metres up in half an hour, and the pressure goes on falling slowly
        val log = log(0 to 757.0, 60 to 756.5, 120 to 756.0, 150 to 751.0, 180 to 750.75)
        assertEquals(-1.5, log.change()!!, 0.001)
        assertNull("a day in the mountains", log(0 to 757.0, 30 to 740.0, 60 to 720.0, 90 to 700.0, 120 to 720.0, 150 to 757.0).change())
    }

    @Test fun `old readings and repeated looks go`() {
        val log = log(0 to 700.0, 200 to 757.0, 201 to 757.0, 202 to 757.1, 330 to 757.1)
        assertEquals(757.1, log.last!!, 0.0)
        assertEquals(0.14, log.change()!!, 0.01)
    }

    /** The same bytes are read by WeatherTests.swift on the iPhone. */
    @Test fun `wire layout`() {
        fun hex(log: PressureLog) = log.payload()?.joinToString("") { "%02x".format(it) }
        assertEquals("931d0080", hex(log(0 to 757.1)))
        assertEquals("931df4ff", hex(log(0 to 757.9, 60 to 757.5, 120 to 757.1)))
        assertNull(hex(log(0 to 0.0)))
    }
}
