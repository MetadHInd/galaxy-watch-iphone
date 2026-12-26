package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class WatchWeatherTest {
    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    /** The same bytes are written by WeatherTests.swift on the iPhone. */
    private val wire = "0000" + "3c382f6b" + "8200" + "2d" + "fe09" + "931d" + "01" + "160e0100" + "02" +
        "0517083752" + "0616fe3558" + "426f676f74c3a1"

    @Test fun `reads what the iPhone writes`() {
        val weather = WatchWeather.parse(bytes(wire))!!
        assertEquals("Bogotá", weather.place)
        assertEquals(1798256700_000L, weather.at)
        assertEquals("13°", weather.degrees(weather.celsius))
        assertEquals("55°", weather.copy(fahrenheit = true).degrees(weather.celsius))
        assertEquals(listOf(WatchWeather.Hour(22, 14, 1, 0)), weather.hours)
        assertEquals(WatchWeather.Day(6, 22, -2, 53, 88), weather.days[1])
        assertFalse(weather.isDay)
        assertEquals("Fog", WatchWeather.title(weather.code))
    }

    /** AncsService draws the tile again only for a different forecast. */
    @Test fun `the same answer twice is the same forecast`() {
        assertEquals(WatchWeather.parse(bytes(wire)), WatchWeather.parse(bytes(wire)))
        assertNotEquals(WatchWeather.parse(bytes(wire)), WatchWeather.parse(bytes(wire.replaceFirst("8200", "8300"))))
    }

    @Test fun `a cut or wrong packet is refused`() {
        val all = bytes(wire)
        for (size in 0 until all.size - 7) assertNull("$size bytes", WatchWeather.parse(all.copyOf(size)))
        assertNull(WatchWeather.parse(bytes("01")))
        assertNull(WatchWeather.parse(all + ByteArray(60)))
    }

    @Test fun `altitude moves with the pressure from the known ground`() {
        val weather = WatchWeather.parse(bytes(wire))!!
        assertEquals(2558, weather.altitude(757.1))
        // About 9 Pa for each metre at this height
        assertEquals(2569.0, weather.altitude(756.1)!!.toDouble(), 2.0)
        assertTrue(weather.altitude(765.0)!! < 2558)
        assertNull(weather.altitude(0.0))
    }

    @Test fun `calendar lines`() {
        val item = "00" + "00943577" + "04" + "4c756e63"
        assertEquals(listOf(AgendaItem(AgendaItem.Kind.EVENT, "Lunc", 2_000_000_000_000L)), AgendaItem.parse(bytes("0001$item")))
        assertEquals(emptyList<AgendaItem>(), AgendaItem.parse(bytes("0000")))
        assertNull(AgendaItem.parse(bytes("0002$item")))
        assertNull(AgendaItem.parse(bytes("0001${item}00")))
        assertNull(AgendaItem.parse(bytes("00010900943577044c756e63")))
        assertNull(AgendaItem.parse(bytes("01")))
    }
}
