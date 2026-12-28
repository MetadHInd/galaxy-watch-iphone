package com.wearos.ancsbridge.voice

import com.wearos.ancsbridge.tools.ToolFrame
import com.wearos.ancsbridge.tools.WatchTools
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

class VoiceNoteTest {
    private val audio = ByteArray(1_300) { (it * 7).toByte() }
    private val note = VoiceNote(3, "wa", "Mamá", 12, audio)

    @Test fun `the start says what comes and for whom`() {
        val start = ByteBuffer.wrap(note.start()).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(3, start.get().toInt())
        assertEquals(12, start.short.toInt())
        assertEquals(audio.size, start.int)
        assertEquals(CRC32().apply { update(audio) }.value.toInt(), start.int)
        assertEquals("wa\u0001Mamá", String(ByteArray(start.remaining()).also(start::get)))
    }

    @Test fun `the pieces rebuild the audio and each fits in one write`() {
        for (link in listOf(VoiceNote.MIN_LINK, 244, 509, 512)) {
            var next = 0
            val rebuilt = note.pieces(link).fold(ByteArray(0)) { all, piece ->
                val frame = ToolFrame(WatchTools.OP_VOICE_DATA, 9, piece).encode()
                assertTrue(frame.size <= link)
                assertNotNull(ToolFrame.decode(frame))
                val head = ByteBuffer.wrap(piece).order(ByteOrder.LITTLE_ENDIAN)
                assertEquals(3, head.get().toInt())
                assertEquals(next, head.int)
                next += head.remaining()
                all + ByteArray(head.remaining()).also(head::get)
            }
            assertArrayEquals(audio, rebuilt)
        }
    }

    @Test fun `nothing to send, too much, or a narrow link are refused`() {
        assertFalse(VoiceNote.fits(ByteArray(0), 512))
        assertFalse(VoiceNote.fits(ByteArray(VoiceNote.MAX_BYTES + 1), 512))
        assertFalse(VoiceNote.fits(audio, 20))
        assertTrue(VoiceNote.fits(audio, 509))
    }

    @Test fun `a start with the longest name fits in the narrowest link`() {
        val long = VoiceNote(255, "wb", "ñ".repeat(60), 120, audio)
        assertTrue(ToolFrame(WatchTools.OP_VOICE_START, 1, long.start()).encode().size <= VoiceNote.MIN_LINK)
    }
}
