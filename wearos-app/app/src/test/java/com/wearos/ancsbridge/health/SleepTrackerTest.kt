package com.wearos.ancsbridge.health

import com.wearos.ancsbridge.health.SleepTracker.Span
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SleepTrackerTest {

    private val minute = 60_000L
    private val hour = 60 * minute
    private val night = 1_000 * hour

    @Test
    fun `a night runs from falling asleep to waking up`() {
        val tracker = SleepTracker()
        assertNull(tracker.onState(asleep = false, at = night - hour))
        assertNull(tracker.onState(asleep = true, at = night))
        assertEquals(Span(night, night + 7 * hour), tracker.onState(asleep = false, at = night + 7 * hour))
        assertNull(tracker.onState(asleep = false, at = night + 8 * hour))
    }

    @Test
    fun `a repeated asleep state keeps the first start`() {
        val tracker = SleepTracker()
        tracker.onState(true, night)
        tracker.onState(true, night + 3 * hour)
        assertEquals(Span(night, night + 6 * hour), tracker.onState(false, night + 6 * hour))
    }

    @Test
    fun `waking up at night leaves two spans without filling the gap`() {
        val tracker = SleepTracker()
        tracker.onState(true, night)
        assertEquals(Span(night, night + 2 * hour), tracker.onState(false, night + 2 * hour))
        tracker.onState(true, night + 2 * hour + 20 * minute)
        assertEquals(Span(night + 2 * hour + 20 * minute, night + 7 * hour), tracker.onState(false, night + 7 * hour))
    }

    @Test
    fun `a night survives an app restart`() {
        val before = SleepTracker()
        before.onState(true, night)
        val after = SleepTracker(before.asleepSince)
        assertEquals(Span(night, night + 7 * hour), after.onState(false, night + 7 * hour))
        assertEquals(0L, after.asleepSince)
    }

    @Test
    fun `flickers and spans too long to be true are dropped`() {
        val tracker = SleepTracker()
        tracker.onState(true, night)
        assertNull(tracker.onState(false, night + 2 * minute))
        tracker.onState(true, night)
        assertNull("the wake up was missed", tracker.onState(false, night + 17 * hour))
        assertEquals(0L, tracker.asleepSince)
    }

    @Test
    fun `a wake up older than the start is ignored`() {
        val tracker = SleepTracker()
        tracker.onState(true, night)
        assertNull(tracker.onState(false, night - hour))
        assertEquals(Span(night, night + 5 * hour), tracker.onState(false, night + 5 * hour))
    }
}
