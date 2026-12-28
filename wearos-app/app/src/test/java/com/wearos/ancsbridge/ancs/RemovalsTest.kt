package com.wearos.ancsbridge.ancs

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RemovalsTest {
    private val removals = Removals(keep = 3)

    @Test
    fun `one that left before its text came is not shown`() {
        removals.added(7)
        assertFalse(7 in removals)
        removals.removed(7)
        assertTrue(7 in removals)
    }

    @Test
    fun `the iPhone may use the number again`() {
        removals.removed(7)
        removals.added(7)
        assertFalse(7 in removals)
    }

    @Test
    fun `only the last ones are kept`() {
        (1L..4L).forEach(removals::removed)
        assertFalse(1 in removals)
        assertTrue(2 in removals && 4 in removals)
    }

    @Test
    fun `removed twice counts as the newest`() {
        listOf(1L, 2L, 3L, 1L, 4L).forEach(removals::removed)
        assertTrue(1 in removals)
        assertFalse(2 in removals)
    }
}
