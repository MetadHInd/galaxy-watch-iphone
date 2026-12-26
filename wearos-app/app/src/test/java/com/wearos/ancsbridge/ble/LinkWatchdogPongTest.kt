package com.wearos.ancsbridge.ble

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LinkWatchdogPongTest {

    @Test
    fun `only the exact one-byte message is a PONG`() {
        assertTrue(isPong(byteArrayOf(0x05)))
        assertFalse(isPong(byteArrayOf()))
        assertFalse(isPong(byteArrayOf(0x05, 0x00)))
        assertFalse(isPong(byteArrayOf(0x04)))
    }
}
