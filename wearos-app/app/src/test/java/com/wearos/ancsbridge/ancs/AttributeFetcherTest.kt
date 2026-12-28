package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.model.AncsEvent
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AttributeFetcherTest {

    private val attrs = listOf(AncsConstants.ATTR_APP_IDENTIFIER, AncsConstants.ATTR_TITLE)

    private fun event(uid: Long) = AncsEvent(eventId = 0, eventFlags = 0, categoryId = 4, categoryCount = 1, notificationUid = uid)

    private fun response(uid: Int, title: String): ByteArray =
        byteArrayOf(0, uid.toByte(), 0, 0, 0) + tuple(0, "app") + tuple(1, title)

    private fun tuple(id: Int, value: String) = byteArrayOf(id.toByte(), value.length.toByte(), 0) + value.toByteArray()

    @Test
    fun `the next request waits for the previous response, not for a fixed time`() = runTest {
        val written = mutableListOf<Int>()
        val fetcher = AttributeFetcher(DataSourceAssembler()) { written += it[1].toInt(); true }
        val queue = launch {
            fetcher.fetch(event(1), attrs)
            fetcher.fetch(event(2), attrs)
        }
        testScheduler.advanceTimeBy(2_000)
        assertEquals("a slow response must not overlap with the next request", listOf(1), written)

        val full = response(1, "Alice")
        assertNull(fetcher.onData(full.copyOfRange(0, 7)))
        assertEquals("Alice", fetcher.onData(full.copyOfRange(7, full.size))?.title)
        runCurrent()
        assertEquals("completed at once", listOf(1, 2), written)
        assertEquals(2_000L, currentTime)

        assertEquals("Bob", fetcher.onData(response(2, "Bob"))?.title)
        queue.join()
    }

    @Test
    fun `a missing response times out and its late data is ignored`() = runTest {
        val fetcher = AttributeFetcher(DataSourceAssembler(), timeoutMs = 5_000) { true }
        assertFalse(fetcher.fetch(event(1), attrs))
        assertEquals(5_000L, currentTime)
        assertNull(fetcher.onData(response(1, "Late")))

        val next = async { fetcher.fetch(event(2), attrs) }
        runCurrent()
        assertNull(fetcher.onData(response(1, "Late")))
        assertEquals("Bob", fetcher.onData(response(2, "Bob"))?.title)
        assertTrue(next.await())
    }

    @Test
    fun `a response without its beginning is asked for again, shorter from then on`() = runTest {
        val lengths = mutableListOf<Int>()
        val fetcher = AttributeFetcher(DataSourceAssembler()) { lengths += (it[13].toInt() and 0xFF) or (it[14].toInt() and 0xFF shl 8); true }
        val first = async { fetcher.fetch(event(1), attrs) }
        runCurrent()
        assertNull(fetcher.onData("the end of a long message".toByteArray()))
        testScheduler.advanceTimeBy(5_001)
        assertEquals("Alice", fetcher.onData(response(1, "Alice"))?.title)
        assertTrue(first.await())
        val second = async { fetcher.fetch(event(2), attrs) }
        runCurrent()
        fetcher.onData(response(2, "Bob"))
        assertTrue(second.await())
        assertEquals(listOf(AncsConstants.MAX_MESSAGE_LENGTH, AttributeFetcher.SHORT_MESSAGE, AttributeFetcher.SHORT_MESSAGE), lengths)
    }

    @Test
    fun `a failed write moves on immediately and clears the request`() = runTest {
        val fetcher = AttributeFetcher(DataSourceAssembler()) { false }
        assertFalse(fetcher.fetch(event(1), attrs))
        assertEquals(0L, currentTime)
        assertNull(fetcher.onData(response(1, "Late")))
    }

    @Test
    fun `losing the link releases the request at once`() = runTest {
        val fetcher = AttributeFetcher(DataSourceAssembler()) { true }
        val pending = async { fetcher.fetch(event(1), attrs) }
        runCurrent()
        fetcher.onLinkLost()
        assertFalse(pending.await())
        assertEquals(0L, currentTime)
    }

    @Test
    fun `losing the link while writing does not wait for the timeout`() = runTest {
        val write = CompletableDeferred<Boolean>()
        val fetcher = AttributeFetcher(DataSourceAssembler()) { write.await() }
        val pending = async { fetcher.fetch(event(1), attrs) }
        runCurrent()
        fetcher.onLinkLost()
        write.complete(true)
        assertFalse(pending.await())
        assertEquals(0L, currentTime)
    }

    @Test
    fun `a response that arrives before the write is confirmed completes the request`() = runTest {
        val write = CompletableDeferred<Boolean>()
        val fetcher = AttributeFetcher(DataSourceAssembler()) { write.await() }
        val pending = async { fetcher.fetch(event(1), attrs) }
        runCurrent()
        assertEquals("Alice", fetcher.onData(response(1, "Alice"))?.title)
        write.complete(true)
        assertTrue(pending.await())
        assertEquals(0L, currentTime)
    }
}
