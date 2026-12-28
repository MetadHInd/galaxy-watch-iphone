package com.wearos.ancsbridge.voice

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

/** An audio or a picture that the user sent from the iPhone. In memory only. */
internal class Shared(val picture: Boolean, val data: ByteArray)

/** Puts together what the iPhone sends in windows over B7 (SHARE_START, SHARE_DATA) and says what to ask for. Pure. */
internal class ShareInbox {
    sealed interface Step {
        /** Tell the iPhone to go on from here. */
        data class Ask(val offset: Int) : Step
        data object Wait : Step
        /** Tell the iPhone it is all here, and show it. */
        class Done(val shared: Shared) : Step
        data object Refuse : Step
    }

    private var number = -1
    private var picture = false
    private var size = 0
    private var checksum = 0L
    private var buffer: ByteArray? = null
    private var have = 0
    private var inWindow = 0

    val busy: Boolean get() = buffer != null
    val current: Int get() = number
    val percent: Int get() = if (size == 0) 0 else (have.toLong() * 100 / size).toInt()

    /** `number u8, kind u8, size u32, CRC32 u32`. */
    fun start(payload: ByteArray): Step {
        clear()
        if (payload.size != 10) return Step.Refuse
        val head = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
        number = head.get().toInt() and 0xff
        picture = head.get().toInt() == 1
        size = head.int
        checksum = head.int.toLong() and 0xffff_ffffL
        if (size !in 1..MAX_BYTES) return Step.Refuse
        buffer = ByteArray(size)
        return Step.Ask(0)
    }

    /** `number u8, offset u32, bytes`. A gap is asked for again at the end of the window, by the caller's timer. */
    fun add(payload: ByteArray): Step {
        val into = buffer ?: return Step.Wait
        if (payload.size <= 5) return Step.Wait
        val head = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN)
        if (head.get().toInt() and 0xff != number || head.int != have) return Step.Wait
        if (head.remaining() > size - have) { clear(); return Step.Refuse }
        val count = head.remaining()
        head.get(into, have, count)
        have += count
        if (have == size) {
            clear()
            return if (CRC32().apply { update(into) }.value == checksum) Step.Done(Shared(picture, into)) else Step.Refuse
        }
        if (++inWindow < WINDOW) return Step.Wait
        inWindow = 0
        return Step.Ask(have)
    }

    /** Nothing came for a while: some piece was lost. */
    fun again(): Step {
        if (!busy) return Step.Wait
        inWindow = 0
        return Step.Ask(have)
    }

    fun clear() { buffer = null; have = 0; inWindow = 0 }

    companion object {
        const val MAX_BYTES = 2 * 1024 * 1024
        const val WINDOW = 16

        /** `number u8, offset u32`. [REFUSED] when it is not wanted. */
        fun request(number: Int, offset: Int): ByteArray =
            ByteBuffer.allocate(5).order(ByteOrder.LITTLE_ENDIAN).put(number.toByte()).putInt(offset).array()
        const val REFUSED = -1
    }
}
