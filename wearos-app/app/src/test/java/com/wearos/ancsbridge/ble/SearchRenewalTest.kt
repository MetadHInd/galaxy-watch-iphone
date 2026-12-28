package com.wearos.ancsbridge.ble

import org.junit.Assert.*
import org.junit.Test

class SearchRenewalTest {
    private val renewal = SearchRenewal()

    @Test fun `directly once and then slowly, less and less often`() {
        val seen = List(8) { renewal.wait / 1_000 to renewal.renew() }
        assertEquals(listOf(20L, 60, 120, 300, 600, 900, 900, 900), seen.map { it.first })
        assertEquals(listOf(true) + List(7) { false }, seen.map { it.second })
    }

    @Test fun `a link starts it over`() {
        repeat(5) { renewal.renew() }
        renewal.reset()
        assertEquals(20_000L, renewal.wait)
        assertTrue(renewal.renew())
    }
}
