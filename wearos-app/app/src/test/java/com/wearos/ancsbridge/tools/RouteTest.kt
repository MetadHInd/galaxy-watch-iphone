package com.wearos.ancsbridge.tools

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

class RouteTest {
    private fun payload(mode: Int, latitude: Int, longitude: Int): ByteArray =
        ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN).put(mode.toByte()).putInt(latitude).putInt(longitude).array()

    @Test
    fun `a route becomes a Google Maps navigation request`() {
        val before = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("es-CO")) // decimal comma would break the address
            assertEquals("google.navigation:q=4.6058000,-74.0555000&mode=w", Route.parse(payload(1, 46_058_000, -740_555_000))!!.navigationUri())
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun `invalid routes are rejected`() {
        assertNull(Route.parse(payload(3, 0, 0)))
        assertNull(Route.parse(payload(-1, 0, 0)))
        assertNull(Route.parse(payload(0, 900_000_001, 0)))
        assertNull(Route.parse(payload(0, 0, Int.MIN_VALUE)))
        assertNull(Route.parse(payload(0, 0, 0).copyOf(8)))
        assertNull(ToolFrame.decode(byteArrayOf(1, 24, 1, 0, 0, 0) + payload(7, 0, 0)))
    }
}
