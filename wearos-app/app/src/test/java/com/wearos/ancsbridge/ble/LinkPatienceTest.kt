package com.wearos.ancsbridge.ble

import org.junit.Assert.*
import org.junit.Test

class LinkPatienceTest {
    @Test fun `a link that bears 5 seconds is left alone`() = assertNull(LinkPatience().onUpdate(500))

    @Test fun `the short one of iOS is asked to be longer, less often each time`() {
        val patience = LinkPatience()
        assertEquals(listOf(500L, 1_000L, 2_000L), List(3) { patience.onUpdate(72) })
        repeat(20) { patience.onUpdate(72) }
        assertEquals(64_000L, patience.onUpdate(72))
        patience.reset()
        assertEquals(500L, patience.onUpdate(72))
    }
}
