package com.wearos.ancsbridge.ble

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AncsDiscoveryRetriesTest {

    @Test
    fun `an unknown device gets two quick retries and then no more`() {
        val retries = AncsDiscoveryRetries()
        assertEquals(2_000L, retries.onAncsMissing(knownIPhone = false))
        assertEquals(2_000L, retries.onAncsMissing(knownIPhone = false))
        assertNull(retries.onAncsMissing(knownIPhone = false))
        assertNull(retries.onAncsMissing(knownIPhone = false))
    }

    @Test
    fun `a known iPhone backs off up to the cap and never stops`() {
        val retries = AncsDiscoveryRetries()
        val delays = List(8) { retries.onAncsMissing(knownIPhone = true) }
        assertEquals(listOf(2_000L, 2_000L, 3_000L, 6_000L, 12_000L, 24_000L, 30_000L, 30_000L), delays)
    }

    @Test
    fun `the backoff does not overflow after days of retries`() {
        val retries = AncsDiscoveryRetries()
        repeat(10_000) { retries.onAncsMissing(knownIPhone = true) }
        assertEquals(30_000L, retries.onAncsMissing(knownIPhone = true))
    }

    @Test
    fun `finding ANCS or a connection asked for by the user starts over`() {
        val retries = AncsDiscoveryRetries()
        repeat(5) { retries.onAncsMissing(knownIPhone = true) }
        retries.reset()
        assertEquals(2_000L, retries.onAncsMissing(knownIPhone = true))
    }
}
