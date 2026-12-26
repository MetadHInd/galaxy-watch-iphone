package com.wearos.ancsbridge.ui

import androidx.compose.ui.geometry.Offset
import com.wearos.ancsbridge.tools.WatchGuide
import com.wearos.ancsbridge.tools.WatchGuide.Tile
import org.junit.Assert.*
import org.junit.Test

class GuideScreenTest {
    @Test fun `turns the short way round`() {
        assertEquals(20f, shortestTurn(350f, 10f), 0.01f)
        assertEquals(-20f, shortestTurn(10f, 350f), 0.01f)
        assertEquals(-90f, shortestTurn(720f, 270f), 0.01f)
    }

    private fun moment(tile: Tile?, left: Long = 5_000, speed: Int = 28, ahead: List<Pair<Int, Int>> = listOf(0 to 0, 0 to 0, 0 to 500)) =
        WatchGuide(WatchGuide.Turn.LEFT, "", 500, left, 200, 0, ahead, false, false, false, tile, speed)

    @Test fun `movement against the same square`() {
        // Going north, the middle of the square comes closer from the north
        assertEquals(Offset(0f, 12f), movement(moment(Tile(1, 0, 100, 800)), moment(Tile(1, 0, 88, 800))))
        assertNull(movement(moment(Tile(1, 0, 300, 800)), moment(Tile(1, 0, 0, 800))))
        assertNull(movement(null, moment(Tile(1, 0, 0, 800))))
    }

    @Test fun `a new square does not make the map jump`() {
        assertEquals(Offset(0f, 28f), movement(moment(Tile(1, 0, 100, 800)), moment(Tile(2, 0, 220, 800), left = 4_972)))
        assertNull(movement(moment(Tile(1, 0, 100, 800)), moment(Tile(2, 0, 220, 800), left = 3_000)))
    }

    @Test fun `the arrow is where the person is, not where they were`() {
        assertEquals(26.6f, nextPlace(moment(null)).y, 0.1f)
        assertEquals(Offset.Zero, nextPlace(moment(null, speed = 0)))
        assertEquals("off the route nobody knows", Offset.Zero, nextPlace(moment(null, ahead = listOf(0 to 0, 90 to 90, 90 to 500))))
        // One second later the glide has nothing left to correct
        val now = moment(Tile(1, 0, 72, 800), left = 4_972)
        val rest = movement(moment(Tile(1, 0, 100, 800)), now)!! - nextPlace(moment(Tile(1, 0, 100, 800)))
        assertEquals(1.4f, rest.y, 0.1f)
    }
}
