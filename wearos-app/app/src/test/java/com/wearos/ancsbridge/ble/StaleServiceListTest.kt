package com.wearos.ancsbridge.ble

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StaleServiceListTest {

    private val stale = StaleServiceList()

    @Test
    fun `an invalid handle asks for a new link`() {
        assertTrue(stale.shouldRelink(StaleServiceList.ATT_INVALID_HANDLE))
    }

    @Test
    fun `other failures do not`() {
        for (status in listOf(0x03, 0x05, 0x0F, 0x85, 0x101)) assertFalse(stale.shouldRelink(status))
    }

    @Test
    fun `only once until a subscription works, so it cannot loop`() {
        assertTrue(stale.shouldRelink(StaleServiceList.ATT_INVALID_HANDLE))
        assertFalse(stale.shouldRelink(StaleServiceList.ATT_INVALID_HANDLE))
        stale.onSubscribed()
        assertTrue(stale.shouldRelink(StaleServiceList.ATT_INVALID_HANDLE))
    }
}
