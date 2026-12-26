package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class MapLookTest {
    @Test fun `the map follows the finger, also when it is turned`() {
        // Finger down: what is ahead comes closer
        MapLook().dragged(0f, 100f, 2f, 0f).let { assertEquals(0f, it.east, 0.1f); assertEquals(50f, it.north, 0.1f) }
        // Heading east, what is ahead is the east
        MapLook().dragged(0f, 100f, 2f, 90f).let { assertEquals(50f, it.east, 0.1f); assertEquals(0f, it.north, 0.1f) }
        // Finger left with the east up: what was on the right is the south
        MapLook().dragged(-100f, 0f, 2f, 90f).let { assertEquals(0f, it.east, 0.1f); assertEquals(-50f, it.north, 0.1f) }
    }

    @Test fun `zoom has limits and asks for wider squares`() {
        assertEquals(MapLook.MAX_ZOOM, MapLook().zoomed(100f).zoom)
        assertEquals(MapLook.MIN_ZOOM, MapLook().zoomed(0.001f).zoom)
        assertEquals(listOf(3, 0, 1, 2), listOf(2f, 1f, 0.4f, 0.12f).map { MapLook(zoom = it).level })
    }

    @Test fun `back to me keeps the kind of map`() {
        val look = MapLook(0.4f, 300f, -100f, satellite = true)
        assertTrue(look.moved && look.changed)
        assertEquals(MapLook(satellite = true), look.centred())
        assertFalse(look.centred().changed)
    }

    @Test fun `shows more way the faster, unless the wrist chose`() {
        fun moment(speed: Int, toTurn: Long = 3_000, seconds: Long = 900) =
            WatchGuide(WatchGuide.Turn.LEFT, "", toTurn, 9_000, seconds, 0, emptyList(), false, false, false, speed = speed)
        assertEquals("10, 60, 100 and 130 km/h", listOf(1f, 0.8f, 0.45f, 0.45f), listOf(3, 17, 28, 36).map { MapLook().byItself(moment(it)).zoom })
        assertEquals("slow at a turn, close", 1.6f, MapLook().byItself(moment(8, toTurn = 150)).zoom, 0f)
        assertEquals("on foot it stays", 1f, MapLook().byItself(moment(1, seconds = 7_000)).zoom, 0f)
        assertEquals(0.4f, MapLook(zoom = 0.4f).byItself(moment(8, toTurn = 150)).zoom, 0f)
    }

    @Test fun `the button goes round three views`() {
        val views = generateSequence(MapLook(satellite = true)) { it.nextView() }.take(4).toList()
        assertEquals(listOf(1f, 0.4f, 2.2f, 1f), views.map { it.zoom })
        assertTrue(views.all { it.satellite })
    }

    @Test fun `what the iPhone reads`() {
        assertArrayEquals(byteArrayOf(3, 1, 0x2C, 1, 0x9C.toByte(), -1), MapLook(0.12f, 300f, -100f, true).payload())
        assertArrayEquals(byteArrayOf(1, 0, 0, 0, 0, 0), MapLook().payload())
    }
}
