package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.tools.ContactBook.Step
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

class ContactBookTest {

    private val book = ContactBook()
    private val sample = "Ana Pérez\u0000+57 300 000 0001\nBruno 🎸\u00006015550000\n".toByteArray()

    private fun header(bytes: ByteArray, size: Int = bytes.size, crc: Long = CRC32().apply { update(bytes) }.value): ByteArray =
        ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(crc.toInt()).putInt(size).array()

    private fun chunk(sequence: Int, bytes: ByteArray): ByteArray =
        ByteBuffer.allocate(2 + bytes.size).order(ByteOrder.LITTLE_ENDIAN).putShort(sequence.toShort()).put(bytes).array()

    private fun send(id: Long, bytes: ByteArray, size: Int = 10): Step {
        var last = book.start(id, header(bytes))
        if (last != Step.SEND_IT) return last
        bytes.toList().chunked(size).forEachIndexed { i, part -> last = book.data(id, chunk(i, part.toByteArray())) }
        return last
    }

    @Test
    fun `a book split inside a character arrives whole`() {
        assertEquals(Step.DONE, send(7, sample))
        assertEquals(listOf("Ana Pérez", "Bruno 🎸"), book.entries.map { it.name })
        assertEquals("+57 300 000 0001", book.entries[0].number)
    }

    @Test
    fun `an unchanged book is not requested again`() {
        send(7, sample)
        assertEquals(Step.HAVE_IT, book.start(8, header(sample)))
        assertEquals(2, book.entries.size)
    }

    @Test
    fun `a lost piece is asked for once and the transfer goes on from there`() {
        send(7, sample)
        val next = "Carla\u0000123\nDiego\u0000456\n".toByteArray()
        val parts = next.toList().chunked(5).map { it.toByteArray() }
        book.start(8, header(next))
        assertEquals(Step.MORE, book.data(8, chunk(0, parts[0])))
        assertEquals(Step.NEXT, book.data(8, chunk(2, parts[2])))
        assertEquals(1, book.nextPiece)
        assertEquals(Step.IGNORED, book.data(8, chunk(3, parts[3])))
        // The repeat loses the same piece: it is asked for again
        assertEquals(Step.NEXT, book.data(8, chunk(2, parts[2])))
        assertEquals("Ana Pérez", book.entries[0].name)
        var last = Step.MORE
        for (i in 1 until parts.size) last = book.data(8, chunk(i, parts[i]))
        assertEquals(Step.DONE, last)
        assertEquals("Carla", book.entries[0].name)
    }

    @Test
    fun `the watch sets the pace of a long book`() {
        val long = (0 until 40).joinToString("") { "P$it\u0000$it\n" }.toByteArray()
        book.start(9, header(long))
        val steps = long.toList().chunked(5).mapIndexed { i, part -> book.data(9, chunk(i, part.toByteArray())) }
        assertEquals(Step.DONE, steps.last())
        steps.dropLast(1).forEachIndexed { i, step ->
            assertEquals(if ((i + 1) % ContactBook.WINDOW == 0) Step.NEXT else Step.MORE, step)
        }
    }

    @Test
    fun `bad sizes, checksums and contents are rejected`() {
        assertEquals(Step.REJECTED, book.start(1, header(sample, size = ContactBook.MAX_BYTES + 1)))
        assertEquals(Step.REJECTED, book.start(1, header(sample, size = -1)))
        book.start(2, header(sample, crc = 5))
        assertEquals(Step.REJECTED, book.data(2, chunk(0, sample)))
        book.start(3, header(sample))
        assertEquals(Step.REJECTED, book.data(3, chunk(0, sample + 1)))
        for (bad in listOf("no number\n", "a\u0000b\u0000c\n", "\u0000123\n", "cut\u0000123")) assertNull(bad, ContactBook.parse(bad.toByteArray()))
        assertNull(ContactBook.parse(byteArrayOf(0x41, 0, 0xC3.toByte(), 10)))
    }

    @Test
    fun `an empty book replaces the old one`() {
        send(7, sample)
        assertEquals(Step.DONE, send(8, ByteArray(0)))
        assertEquals(0, book.entries.size)
    }
}
