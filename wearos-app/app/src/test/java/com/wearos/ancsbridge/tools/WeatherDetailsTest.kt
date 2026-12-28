package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test
import java.util.Locale

class WeatherDetailsTest {
    /** The same bytes are written by WeatherTests.swift on the iPhone. */
    private val wire = "b8d7316b000a005317009c006c01d600040ba8015f2711001400f101be03a82200"
    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    @Test fun `reads every figure`() {
        val more = WeatherDetails.parse(bytes(wire))!!
        assertEquals(1798428600_000L, more.at)
        assertFalse(more.miles)
        assertEquals(listOf(1.0, 2.3, 15.6, 36.4, 0.4, 1007.9, 1.7, 2.0), listOf(more.feels, more.dew, more.wind, more.gusts, more.uv, more.seaLevel, more.rainPast, more.rainNext))
        assertEquals(listOf(83, 214, 4240, 34), listOf(more.humidity, more.windFrom, more.visibility, more.air))
        assertEquals(listOf(8 * 60 + 17, 15 * 60 + 58), listOf(more.sunrise, more.sunset))
        assertEquals("Waning gibbous", more.moonTitle)
    }

    @Test fun `what is unknown stays unknown`() {
        val more = WeatherDetails.parse(bytes("b8d7316b010080ff0080" + "ff".repeat(20) + "00ffff"))!!
        assertTrue(more.miles)
        assertTrue(listOf(more.feels, more.humidity, more.dew, more.wind, more.gusts, more.windFrom, more.uv, more.uvMax, more.visibility,
            more.seaLevel, more.rainPast, more.rainNext, more.sunrise, more.sunset, more.air).all { it == null })
        assertEquals("New moon", more.moonTitle)
        assertEquals(0, more.moonLight)
    }

    @Test fun `rejects other sizes and impossible figures`() {
        for (size in listOf(0, 20, 32, 34)) assertNull(WeatherDetails.parse(ByteArray(size)))
        assertNull("humidity", WeatherDetails.parse(bytes(wire).also { it[7] = 101 }))
        assertNull("wind from 400 degrees", WeatherDetails.parse(bytes(wire).also { it[14] = 0x90.toByte(); it[15] = 1 }))
        assertNull("frame", ToolFrame.decode(ToolFrameTestBytes.of(40, ByteArray(32))))
        assertNotNull(ToolFrame.decode(ToolFrameTestBytes.of(40, bytes(wire))))
        assertNotNull(ToolFrame.decode(ToolFrameTestBytes.of(39, byteArrayOf())))
        assertNull(ToolFrame.decode(ToolFrameTestBytes.of(39, ByteArray(3))))
    }

    @Test fun `units and words`() {
        Locale.setDefault(Locale.US)
        val more = WeatherDetails.parse(bytes(wire))!!
        assertEquals(listOf("16 km/h", "4.2 km", "12 km", "1.7 mm", "0 mm", "12 mm"),
            listOf(more.speed(15.6), more.distance(4240), more.distance(12_000), more.rain(1.7), more.rain(0.0), more.rain(12.4)))
        assertEquals(listOf("10 mph", "2.6 mi", "0.07 in"), more.copy(miles = true).let { listOf(it.speed(15.6), it.distance(4240), it.rain(1.7)) })
        assertEquals(listOf("N", "NE", "SW", "N"), listOf(0, 45, 214, 338).map(WeatherDetails::wind))
        assertEquals(listOf("Low", "High", "Extreme"), listOf(2.4, 7.0, 11.0).map(WeatherDetails::uv))
        assertEquals(listOf("Falling", "Steady", "Rising"), listOf(-1.2, 0.9, 1.0).map(WeatherDetails::trend))
    }
}

private object ToolFrameTestBytes {
    fun of(op: Int, payload: ByteArray) = byteArrayOf(1, op.toByte(), 7, 0, 0, 0) + payload
}
