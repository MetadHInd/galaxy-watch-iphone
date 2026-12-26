package com.wearos.ancsbridge.tools

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

/** Asks the iPhone for one photo at a time, the newest wish first: what is on the screen now. Pure. */
internal class ContactPhotos(private val maxPieces: Int = MAX_PIECES, private val ask: (Long) -> Unit) {
    companion object {
        const val MAX_PIECES = 16
        private const val MAX_WAITING = 24

        /** The same CRC-32 the iPhone computes for a line of the address book. */
        fun key(contact: WatchTools.Contact): Long =
            CRC32().apply { update("${contact.name}\u0000${contact.number}".toByteArray()) }.value
    }

    /** [image] is null for a contact without photo. */
    class Photo(val key: Long, val image: ByteArray?)

    private val waiting = ArrayDeque<Long>()
    private val known = HashSet<Long>()
    var current: Long? = null
        private set
    private val pieces = ArrayList<ByteArray>()

    fun want(key: Long) {
        if (key in known || key == current) return
        waiting.remove(key)
        waiting.addFirst(key)
        while (waiting.size > MAX_WAITING) waiting.removeLast()
        if (current == null) next()
    }

    /** Nil until a photo is complete. A piece out of order drops that photo, which can be asked again. */
    fun piece(payload: ByteArray): Photo? {
        if (payload.size < 6) return null
        val key = ByteBuffer.wrap(payload).order(ByteOrder.LITTLE_ENDIAN).getInt().toLong() and 0xffff_ffffL
        val index = payload[4].toInt() and 0xFF
        val count = payload[5].toInt() and 0xFF
        if (key != current) return null
        if (count == 0) return finish(null)
        if (count > maxPieces || index != pieces.size || index >= count || payload.size == 6) {
            skip()
            return null
        }
        pieces += payload.copyOfRange(6, payload.size)
        return if (pieces.size == count) finish(pieces.fold(ByteArray(0)) { all, part -> all + part }) else null
    }

    private fun finish(image: ByteArray?): Photo {
        val photo = Photo(checkNotNull(current), image)
        known += photo.key
        next()
        return photo
    }

    /** The answer did not come or came broken: go on with the next one. */
    fun skip() = next()

    fun forget(key: Long) { known.remove(key) }

    private fun next() {
        pieces.clear()
        current = waiting.removeFirstOrNull()
        current?.let(ask)
    }

    fun clear() {
        waiting.clear()
        known.clear()
        pieces.clear()
        current = null
    }

    /** The link is gone: what was on its way will not arrive. */
    fun pause() {
        waiting.clear()
        pieces.clear()
        current = null
    }
}
