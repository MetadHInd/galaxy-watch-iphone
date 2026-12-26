package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.tools.AgendaItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot

class RingHomeTest {
    @Test fun `every circle fits on a round screen and none overlap`() {
        assertEquals(8, Ring.around.size)
        for (spot in Ring.around) {
            assertTrue("$spot leaves the screen", hypot(spot.x, spot.y) + Ring.SIZE / 2 <= 0.5f)
            assertTrue("$spot covers the middle", hypot(spot.x, spot.y) >= (Ring.SIZE + Ring.CENTER) / 2 + 0.015f)
        }
        for (a in 0 until 8) for (b in a + 1 until 8) {
            assertTrue(hypot(Ring.around[a].x - Ring.around[b].x, Ring.around[a].y - Ring.around[b].y) >= Ring.SIZE + 0.02f)
        }
    }

    @Test fun `circles are easy to touch on the smallest watch`() {
        assertTrue(Ring.SIZE * 192 >= 48)
    }

    @Test fun `calendar days in order, all day first`() {
        fun item(kind: AgendaItem.Kind, hour: Long) = AgendaItem(kind, "$hour", hour * 3_600_000)
        val days = agendaByDay(listOf(item(AgendaItem.Kind.EVENT, 30), item(AgendaItem.Kind.EVENT, 5), item(AgendaItem.Kind.ALL_DAY, 6)), java.time.ZoneOffset.UTC)
        assertEquals(listOf(listOf("6", "5"), listOf("30")), days.map { (_, all) -> all.map { it.title } })
    }

    @Test fun `always eight actions, whatever the watch has installed`() {
        for (music in listOf(true, false)) for (maps in listOf(true, false)) {
            val actions = homeActions(music, maps)
            assertEquals(8, actions.size)
            assertEquals(8, actions.toSet().size)
            assertEquals(music, HomeAction.MUSIC in actions)
            assertEquals(maps, HomeAction.MAPS in actions)
            assertEquals(HomeAction.MORE, actions.last())
        }
    }

    @Test fun `the center shows what matters first`() {
        assertEquals(Hub.WAIT, hub(online = false, busy = true, paired = false, sensors = false))
        assertEquals(Hub.PAIR, hub(online = false, busy = false, paired = false, sensors = true))
        assertEquals(Hub.CONNECT, hub(online = false, busy = false, paired = true, sensors = true))
        assertEquals(Hub.HEALTH, hub(online = true, busy = false, paired = true, sensors = false))
        assertEquals(Hub.STEPS, hub(online = true, busy = false, paired = true, sensors = true))
        assertEquals("a route is always one tap away", Hub.ROUTE, hub(online = false, busy = true, paired = true, sensors = false, route = true))
    }
}
