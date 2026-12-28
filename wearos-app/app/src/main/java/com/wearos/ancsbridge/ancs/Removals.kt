package com.wearos.ancsbridge.ancs

/**
 * What the iPhone took off lately. The text of a notification comes a moment after its notice: a call that ends or a
 * message that is read in between must not appear afterwards, as nothing would ever take it off. Main thread. Pure.
 */
internal class Removals(private val keep: Int = 64) {
    private val uids = LinkedHashSet<Long>()

    /** Also when the iPhone uses the number again for another one. */
    fun added(uid: Long) { uids.remove(uid) }

    fun removed(uid: Long) {
        uids.remove(uid)
        uids.add(uid)
        if (uids.size > keep) uids.remove(uids.first())
    }

    operator fun contains(uid: Long): Boolean = uid in uids
}
