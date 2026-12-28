package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class WatchGuideTest {
    /** The same bytes are written by RouteLinkTests.swift. */
    private val wire = ("0006" + "78000000" + "dc050000" + "58020000" + "0e01" + "04030201" + "0a00ecff" + "2003" + "0e01" + "1c" + "02" + "00000000" + "fbff2c01" + "43616c6c65203330")
        .chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    @Test fun `reads what the iPhone writes`() {
        val guide = WatchGuide.parse(wire)!!
        assertEquals(WatchGuide.Turn.RIGHT, guide.turn)
        assertEquals("Calle 30", guide.text)
        assertEquals("120 m", guide.distance(guide.toTurn))
        assertEquals("1.5 km", guide.distance(guide.left))
        assertEquals("10 min", guide.time())
        assertEquals(270, guide.heading)
        assertEquals(WatchGuide.Tile(0x01020304, 10, -20, 800, 270), guide.tile)
        assertEquals(listOf(0 to 0, -5 to 300), guide.ahead)
    }

    @Test fun `the iPhone says when, and how fast`() {
        val far = WatchGuide.parse(wire)!!
        assertEquals(listOf(false, false, 28), listOf(far.near, far.close, far.speed))
        val near = WatchGuide.parse(wire.copyOf().also { it[0] = 8 })!!
        assertEquals(listOf(true, false), listOf(near.near, near.close))
        val now = WatchGuide.parse(wire.copyOf().also { it[0] = 24 })!!
        assertEquals(listOf(true, true, false), listOf(now.near, now.close, now.arrived))
    }

    @Test fun `only the street, as the arrow says the rest`() {
        val guide = WatchGuide.parse(wire)!!
        assertEquals("Vía Jardín del Río", guide.copy(text = "Turn right onto Vía Jardín del Río").street)
        assertEquals("Calle 30", guide.copy(text = "Gira a la derecha hacia Calle 30").street)
        assertEquals("Turn right", guide.copy(text = "Turn right").street)
        assertEquals("Continue onto Calle 30", guide.copy(turn = WatchGuide.Turn.STRAIGHT, text = "Continue onto Calle 30").street)
    }

    @Test fun `the turn is marked on the path`() {
        val guide = WatchGuide.parse(wire)!!.copy(ahead = listOf(5 to 5, 0 to 0, 0 to 100, 100 to 100))
        assertEquals(listOf(0.0 to 80.0, 0.0 to 100.0, 20.0 to 100.0), guide.stretch(80.0, 120.0))
        assertEquals(listOf(0.0 to 0.0, 0.0 to 10.0), guide.stretch(-10.0, 10.0))
        assertEquals(emptyList<Any>(), guide.stretch(190.0, 230.0))
    }

    @Test fun `a cut or wrong packet is refused`() {
        for (size in 0 until 35) assertNull("$size", WatchGuide.parse(wire.copyOf(size)))
        assertNull(WatchGuide.parse(wire.copyOf().also { it[1] = 9 }))
        assertNull(WatchGuide.parse(wire + ByteArray(80)))
    }

    private fun TurnBuzz.at(guide: WatchGuide, vararg metres: Long) = metres.map {
        // As the iPhone says it, at these speeds
        val (near, close) = if (guide.fast) 200 to 50 else 40 to 15
        next(guide.copy(toTurn = it, near = guide.arrived || it <= near, close = guide.arrived || it <= close))
    }

    @Test fun `on foot, one warning and one at the turn`() {
        val foot = WatchGuide.parse(wire)!!
        assertEquals(listOf(null, TurnBuzz.Kind.SOON, null, TurnBuzz.Kind.NOW, null), TurnBuzz().at(foot, 120, 40, 20, 14, 3))
    }

    @Test fun `in a car, sooner`() {
        val car = WatchGuide.parse(wire)!!.copy(left = 9000)
        assertEquals(listOf(null, TurnBuzz.Kind.SOON, null, TurnBuzz.Kind.NOW), TurnBuzz().at(car, 230, 195, 90, 45))
    }

    @Test fun `a shaky place does not repeat it, the next turn does`() {
        val foot = WatchGuide.parse(wire)!!
        val buzz = TurnBuzz()
        assertEquals(listOf(TurnBuzz.Kind.NOW, null, null, null), buzz.at(foot, 14, 18, 45, 13))
        assertEquals("the same words, another turn", listOf(null, TurnBuzz.Kind.SOON), buzz.at(foot, 300, 39))
        assertEquals("already close to a new one", listOf(TurnBuzz.Kind.NOW), buzz.at(foot.copy(text = "Calle 31"), 10))
    }

    @Test fun `arriving is felt once`() {
        val end = WatchGuide.parse(wire)!!.copy(arrived = true, text = "You have arrived", toTurn = 5)
        val buzz = TurnBuzz()
        assertEquals(TurnBuzz.Kind.ARRIVED, buzz.next(end))
        assertNull(buzz.next(end))
    }

    @Test fun `one is right, two are left, and nothing else`() {
        val turns = WatchGuide.Turn.entries.associateWith { TurnBuzz.pattern(TurnBuzz.Kind.NOW, it, fast = false)?.size?.div(2) }
        assertEquals(1, turns[WatchGuide.Turn.RIGHT])
        assertEquals(1, turns[WatchGuide.Turn.SLIGHT_RIGHT])
        assertEquals(2, turns[WatchGuide.Turn.LEFT])
        assertEquals(2, turns[WatchGuide.Turn.U_TURN])
        assertNull(turns[WatchGuide.Turn.STRAIGHT])
        assertNull(TurnBuzz.pattern(TurnBuzz.Kind.SOON, WatchGuide.Turn.LEFT, fast = true))
        for (fast in listOf(false, true)) assertArrayEquals("three short ones at the end", longArrayOf(0, 150, 100, 150, 100, 150),
            TurnBuzz.pattern(TurnBuzz.Kind.ARRIVED, WatchGuide.Turn.ARRIVE, fast))
        assertArrayEquals(longArrayOf(0, 320, 180, 320), TurnBuzz.pattern(TurnBuzz.Kind.NOW, WatchGuide.Turn.LEFT, fast = true))
    }
}
