package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.zip.CRC32

/**
 * The iPhone's whole address book, received in order over B7. Memory only. It outlives a lost link,
 * so an unchanged book (same checksum) is not sent again on every reconnection.
 */
internal class ContactBook {

    companion object {
        const val MAX_BYTES = 512 * 1024
        const val MAX_CONTACTS = 5_000
        /** Pieces sent before waiting for the watch: Android drops notifications that arrive in a flood. */
        const val WINDOW = 16

        /** `name NUL number LF` for each entry. Null when anything is malformed. */
        fun parse(bytes: ByteArray): List<WatchTools.Contact>? {
            val text = try {
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString()
            } catch (_: CharacterCodingException) {
                return null
            }
            if (text.isEmpty()) return emptyList()
            if (!text.endsWith('\n')) return null
            return text.dropLast(1).split('\n').map { line ->
                val fields = line.split('\u0000')
                if (fields.size != 2 || fields.any { it.isBlank() }) return null
                WatchTools.Contact(fields[0], fields[1])
            }.takeIf { it.size <= MAX_CONTACTS }
        }
    }

    /** NEXT asks for the pieces from [nextPiece] on: a window is complete or one was lost. */
    enum class Step { HAVE_IT, SEND_IT, MORE, NEXT, DONE, REJECTED, IGNORED }

    var entries: List<WatchTools.Contact> = emptyList()
        private set
    private var checksum: Long? = null

    private var transferId = 0L
    private var expectedChecksum = 0L
    var nextPiece = 0
        private set
    private var strayPiece = -1
    private var buffer: ByteBuffer? = null

    fun start(id: Long, payload: ByteArray): Step {
        cancelTransfer()
        val header = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
        val crc = header.int.toLong() and 0xffff_ffffL
        val size = header.int
        if (size !in 0..MAX_BYTES) return Step.REJECTED
        if (crc == checksum) return Step.HAVE_IT
        transferId = id
        expectedChecksum = crc
        buffer = ByteBuffer.allocate(size)
        return if (size == 0) finish() else Step.SEND_IT
    }

    fun data(id: Long, payload: ByteArray): Step {
        val target = buffer ?: return Step.IGNORED
        if (id != transferId) return Step.IGNORED
        val sequence = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN).short.toInt() and 0xffff
        val size = payload.size - 2
        if (sequence != nextPiece) {
            // Ask once per loss: the rest of that window is still on its way. Going back means a new attempt.
            val ask = strayPiece < 0 || sequence <= strayPiece
            strayPiece = sequence
            return if (ask) Step.NEXT else Step.IGNORED
        }
        if (size > target.remaining()) {
            cancelTransfer()
            return Step.REJECTED
        }
        strayPiece = -1
        target.put(payload, 2, size)
        nextPiece++
        return when {
            !target.hasRemaining() -> finish()
            nextPiece % WINDOW == 0 -> Step.NEXT
            else -> Step.MORE
        }
    }

    private fun finish(): Step {
        val bytes = buffer?.array() ?: return Step.IGNORED
        val expected = expectedChecksum
        cancelTransfer()
        if (CRC32().apply { update(bytes) }.value != expected) return Step.REJECTED
        entries = parse(bytes) ?: return Step.REJECTED
        checksum = expected
        return Step.DONE
    }

    fun cancelTransfer() {
        transferId = 0L
        nextPiece = 0
        strayPiece = -1
        buffer = null
    }

    fun clear() {
        cancelTransfer()
        entries = emptyList()
        checksum = null
    }
}
