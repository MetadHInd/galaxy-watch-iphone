package com.wearos.ancsbridge.tools

import android.os.BatteryManager
import org.junit.Assert.*
import org.junit.Test

class ChargeStateTest {
    private fun charging(millis: Long) = ChargeState.of(BatteryManager.BATTERY_STATUS_CHARGING, millis)

    @Test fun `minutes to full travel in two bytes`() {
        assertArrayEquals(byteArrayOf(1, 72, 0), charging(71 * 60_000L + 39_000).payload())
        assertArrayEquals(byteArrayOf(1, 0x2C, 1), charging(300 * 60_000L).payload())
    }

    @Test fun `unknown, off the charger and full`() {
        assertArrayEquals(byteArrayOf(1, -1, -1), charging(-1).payload())
        assertArrayEquals(byteArrayOf(0, -1, -1), ChargeState.of(BatteryManager.BATTERY_STATUS_DISCHARGING, 5_000).payload())
        assertArrayEquals(byteArrayOf(2, -1, -1), ChargeState.of(BatteryManager.BATTERY_STATUS_FULL, -1).payload())
    }

    @Test fun `only a real change is sent`() {
        val now = charging(60 * 60_000L)
        assertTrue(now.isNews(null))
        assertFalse(charging(58 * 60_000L).isNews(now))
        assertTrue(charging(57 * 60_000L).isNews(now))
        assertTrue(charging(-1).isNews(now))
        assertTrue(ChargeState.of(BatteryManager.BATTERY_STATUS_DISCHARGING, -1).isNews(now))
    }
}
