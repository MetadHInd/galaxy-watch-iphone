package com.wearos.ancsbridge.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TodayStatsTest {

    @Test
    fun `daily totals only grow within a day`() {
        val stats = TodayStats().withSteps(10, 500).withSteps(10, 420).withDistance(10, 310.0)
        assertEquals(500L, stats.steps)
        assertEquals(310.0, stats.distanceM!!, 0.0)
    }

    @Test
    fun `a new day starts from zero and late points do not bring yesterday back`() {
        val stats = TodayStats().withSteps(10, 9_000).withDistance(10, 5_000.0).withHeartRate(70, 1_000).withSteps(11, 12)
        assertEquals(12L, stats.steps)
        assertNull(stats.distanceM)
        assertEquals(70, stats.bpm)
        assertEquals(12L, stats.withSteps(10, 9_100).steps)
    }

    @Test
    fun `the parts of a night add up and the next day starts empty`() {
        val stats = TodayStats().withSleep(10, 120).withSleep(10, 290)
        assertEquals(410L, stats.sleepMinutes)
        assertNull(stats.on(11).sleepMinutes)
    }

    @Test
    fun `an older heart rate does not replace a newer one`() {
        assertEquals(80, TodayStats().withHeartRate(80, 2_000).withHeartRate(60, 1_000).bpm)
    }
}
