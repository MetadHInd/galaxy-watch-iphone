package com.wearos.ancsbridge.tools

import org.junit.Assert.*
import org.junit.Test

class ContactPhotosTest {
    private val asked = mutableListOf<Long>()
    private val photos = ContactPhotos { asked += it }
    private fun piece(key: Int, index: Int, count: Int, vararg data: Int) =
        photos.piece(byteArrayOf(key.toByte(), 0, 0, 0, index.toByte(), count.toByte()) + data.map { it.toByte() })

    @Test fun `one at a time and the newest first`() {
        photos.want(1); photos.want(2); photos.want(3); photos.want(1)
        assertEquals(listOf(1L), asked)
        assertNull(piece(1, 0, 2, 7))
        val photo = piece(1, 1, 2, 8, 9)!!
        assertArrayEquals(byteArrayOf(7, 8, 9), photo.image)
        assertEquals(listOf(1L, 3L), asked)
        assertNull(piece(3, 0, 0)!!.image)
        assertEquals(listOf(1L, 3L, 2L), asked)
        photos.want(1)
        photos.skip()
        assertNull(photos.current)
    }

    @Test fun `a lost piece drops the photo and it can be asked again`() {
        photos.want(1)
        assertNull(piece(1, 1, 2, 8))
        assertNull(photos.current)
        photos.want(1)
        assertEquals(listOf(1L, 1L), asked)
        assertNull(piece(2, 0, 1, 1))
        assertNull(piece(1, 0, 200, 1))
        assertNull(photos.piece(ByteArray(3)))
    }

    /** The same value is checked in WatchReplyAndContactsTests.swift. */
    @Test fun `key matches the iPhone`() {
        assertEquals(KEY, ContactPhotos.key(WatchTools.Contact("Ana", "1")))
    }
    private companion object { const val KEY = 1619240953L }
}
