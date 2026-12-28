package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class RouteMapTest {
    private val map = RouteMap(most = 100)
    private val first = 5L shl 14 or 7
    private fun keep(key: Long, size: Int = 10) = map.keep(key, ByteArray(size))

    @Test fun `the way ahead is asked for in order, from here`() {
        assertEquals(first, map.missing(first, 0))
        keep(first); keep(first + 2)
        assertEquals(first + 1, map.missing(first, 0))
        keep(first + 1)
        assertEquals(first + 3, map.missing(first, 0))
    }

    @Test fun `a square that is not drawn yet is asked again later, sooner when it is close`() {
        keep(first)
        map.absent(first + 1, 1_000)
        assertNull(map.missing(first, 4_000))
        assertEquals(first + 1, map.missing(first, 5_000))
        for (key in first..first + 9) keep(key, 1)
        map.absent(first + 10, 1_000)
        assertNull(map.missing(first, 30_000))
        assertEquals(first + 10, map.missing(first, 31_000))
    }

    @Test fun `squares off the route have no next one`() {
        val loose = 5L shl 14 or 1_001
        assertEquals(loose, map.missing(loose, 0))
        keep(loose)
        assertNull(map.missing(loose, 0))
        val last = 5L shl 14 or 1_000
        keep(last)
        assertNull(map.missing(last, 0))
    }

    @Test fun `the oldest make room, and nothing stays after the trip`() {
        val gone = (0L..11L).flatMap { keep(first + it) }
        assertEquals(listOf(first, first + 1), gone)
        assertNull(map[first])
        assertNotNull(map[first + 11])
        map.clear()
        assertNull(map[first + 11])
        assertEquals(first, map.missing(first, 0))
        assertEquals("room again", emptyList<Long>(), keep(first, 100))
    }
}
