package com.wearos.ancsbridge.health

import org.junit.Assert.*
import org.junit.Test

class StepsLedgerTest {
    private val ledger = StepsLedger()
    private fun known(counted: Long = 1_000, last: Long = 5_000) = ledger.restore(StepsLedger.State(1, counted, last, 0))
    private fun total(steps: Long, at: Long, day: Long = 1, dayStart: Long = 0) = ledger.total(steps, at, day, dayStart)

    @Test fun `steps walked while the app was closed come back once`() {
        known()
        assertEquals(DailyCounter.Delta(250, 5_000, 9_000), total(1_250, 9_000))
        assertNull(total(1_400, 9_500))
        assertEquals(StepsLedger.State(1, 1_250, 9_000, 9_000), ledger.snapshot())
    }

    @Test fun `nothing is invented while it listens`() {
        known()
        assertNull(total(1_000, 6_000))
        // The total often comes before the interval that explains it
        assertNull(total(1_100, 7_000))
        assertEquals(100, ledger.interval(100, 6_000, 7_000, 1))
        assertEquals(1_100, ledger.snapshot()!!.counted)
    }

    @Test fun `an interval already credited is not counted again`() {
        known()
        total(1_250, 9_000)
        assertEquals(0, ledger.interval(200, 6_000, 8_000, 1))
        assertEquals("only what came after", 50, ledger.interval(100, 8_000, 10_000, 1))
        assertEquals(30, ledger.interval(30, 10_000, 11_000, 1))
        assertEquals(1_330, ledger.snapshot()!!.counted)
    }

    @Test fun `intervals that arrive with the total leave nothing to credit`() {
        known()
        assertEquals(250, ledger.interval(250, 5_000, 9_000, 1))
        assertNull(total(1_250, 9_000))
    }

    @Test fun `closed at midnight, the new day counts from its start`() {
        known()
        assertEquals(DailyCounter.Delta(80, 100_000, 120_000), total(80, 120_000, day = 2, dayStart = 100_000))
    }

    @Test fun `the first time only takes note, so that steps already sent are not repeated`() {
        assertEquals(40, ledger.interval(40, 0, 1_000, 1))
        assertNull(total(3_000, 2_000))
        ledger.resumed()
        assertEquals(DailyCounter.Delta(20, 2_000, 4_000), total(3_020, 4_000))
    }

    @Test fun `a smaller total or an old day changes nothing`() {
        known()
        assertNull(total(900, 9_000))
        ledger.resumed()
        assertNull(total(5_000, 9_000, day = 0))
        assertEquals(1_000, ledger.snapshot()!!.counted)
    }
}
