package com.wearos.ancsbridge.voice

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

/**
 * A reply recorded on the watch, cut into payloads for the iPhone (B7, VOICE_START and VOICE_DATA).
 * [app] is the short code of [com.wearos.ancsbridge.ancs.MessageReply]. In memory only.
 */
internal class VoiceNote(val number: Int, val app: String, val sender: String, val seconds: Int, val audio: ByteArray) {

    /** `number u8, seconds u16, size u32, CRC32 u32, app SOH sender`. */
    fun start(): ByteArray {
        val who = "$app\u0001$sender".toByteArray()
        return ByteBuffer.allocate(START_BYTES + who.size).order(ByteOrder.LITTLE_ENDIAN).put(number.toByte()).putShort(seconds.toShort())
            .putInt(audio.size).putInt(CRC32().apply { update(audio) }.value.toInt()).put(who).array()
    }

    /** `number u8, offset u32, bytes`, in order. [link] is the largest frame the link takes: a longer write would be split and refused. */
    fun pieces(link: Int): List<ByteArray> {
        val most = link - FRAME_BYTES - PIECE_BYTES
        return (audio.indices step most).map { at ->
            val end = minOf(at + most, audio.size)
            ByteBuffer.allocate(PIECE_BYTES + end - at).order(ByteOrder.LITTLE_ENDIAN).put(number.toByte()).putInt(at).put(audio, at, end - at).array()
        }
    }

    companion object {
        const val START_BYTES = 11
        private const val PIECE_BYTES = 5
        private const val FRAME_BYTES = 6
        /** A start frame with a long name has to fit in one write. */
        const val MIN_LINK = 160
        const val MAX_SECONDS = 120
        const val MAX_BYTES = 600 * 1024

        fun fits(audio: ByteArray, link: Int): Boolean = audio.size in 1..MAX_BYTES && link >= MIN_LINK
    }
}
