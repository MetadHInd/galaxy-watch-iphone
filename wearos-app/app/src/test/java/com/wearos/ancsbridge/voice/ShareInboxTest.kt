package com.wearos.ancsbridge.voice

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

class ShareInboxTest {
    private val data = ByteArray(9_000) { (it * 5).toByte() }
    private val inbox = ShareInbox()

    private fun start(size: Int = data.size, crc: Long = CRC32().apply { update(data) }.value, kind: Int = 0) =
        ByteBuffer.allocate(10).order(ByteOrder.LITTLE_ENDIAN).put(7).put(kind.toByte()).putInt(size).putInt(crc.toInt()).array()

    private fun piece(at: Int, count: Int = 171, number: Int = 7): ByteArray {
        val bytes = data.copyOfRange(at, minOf(at + count, data.size))
        return ByteBuffer.allocate(5 + bytes.size).order(ByteOrder.LITTLE_ENDIAN).put(number.toByte()).putInt(at).put(bytes).array()
    }

    @Test fun `it asks window by window until it is whole`() {
        var step = inbox.start(start(kind = 1))
        var asked = 0
        while (step is ShareInbox.Step.Ask) {
            asked++
            var at = step.offset
            repeat(ShareInbox.WINDOW) { if (at < data.size) { step = inbox.add(piece(at)); at += 171 } }
        }
        val done = step as ShareInbox.Step.Done
        assertArrayEquals(data, done.shared.data)
        assertTrue(done.shared.picture)
        assertEquals(4, asked)
        assertFalse(inbox.busy)
    }

    @Test fun `a lost piece is asked for again`() {
        inbox.start(start())
        inbox.add(piece(0))
        assertEquals(ShareInbox.Step.Wait, inbox.add(piece(342)))
        assertEquals(ShareInbox.Step.Ask(171), inbox.again())
        assertEquals(ShareInbox.Step.Wait, inbox.add(piece(171)))
        assertEquals(ShareInbox.Step.Wait, inbox.add(piece(171)))
        assertEquals(ShareInbox.Step.Wait, inbox.add(piece(342, number = 8)))
        assertEquals(ShareInbox.Step.Ask(342), inbox.again())
    }

    @Test fun `wrong sizes and checksums are refused`() {
        assertEquals(ShareInbox.Step.Refuse, inbox.start(ByteArray(9)))
        for (size in listOf(0, -1, ShareInbox.MAX_BYTES + 1)) assertEquals(ShareInbox.Step.Refuse, inbox.start(start(size)))
        assertEquals(ShareInbox.Step.Wait, inbox.add(piece(0)))
        inbox.start(start(size = 100))
        assertEquals(ShareInbox.Step.Refuse, inbox.add(piece(0)))
        inbox.start(start(size = 171, crc = 1))
        assertEquals(ShareInbox.Step.Refuse, inbox.add(piece(0)))
        assertEquals(ShareInbox.Step.Wait, inbox.again())
    }
}
