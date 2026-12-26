package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.ble.AncsConstants
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayOutputStream

class DataSourceAssemblerTest {

    private lateinit var assembler: DataSourceAssembler

    @Before
    fun setup() {
        assembler = DataSourceAssembler()
    }

    @Test
    fun `parse single-fragment response`() {
        val requestedAttrs = listOf(
            AncsConstants.ATTR_APP_IDENTIFIER,
            AncsConstants.ATTR_TITLE,
            AncsConstants.ATTR_MESSAGE
        )

        assembler.expectNotificationAttributes(
            uid = 0x42,
            requestedAttributes = requestedAttrs,
            category = AncsConstants.CATEGORY_SOCIAL,
            flags = 0
        )

        val response = buildResponse(
            commandId = 0,
            uid = 0x42,
            attributes = listOf(
                0 to "com.apple.MobileSMS",
                1 to "John",
                3 to "Hello world"
            )
        )

        val notification = assembler.onDataReceived(response)

        assertNotNull(notification)
        assertEquals(0x42L, notification!!.uid)
        assertEquals("com.apple.MobileSMS", notification.appIdentifier)
        assertEquals("John", notification.title)
        assertEquals("Hello world", notification.message)
        assertEquals(AncsConstants.CATEGORY_SOCIAL, notification.categoryId)
    }

    @Test
    fun `parse multi-fragment response`() {
        val requestedAttrs = listOf(
            AncsConstants.ATTR_APP_IDENTIFIER,
            AncsConstants.ATTR_TITLE
        )

        assembler.expectNotificationAttributes(
            uid = 1,
            requestedAttributes = requestedAttrs,
            category = AncsConstants.CATEGORY_EMAIL,
            flags = 0
        )

        val fullResponse = buildResponse(
            commandId = 0,
            uid = 1,
            attributes = listOf(
                0 to "com.google.Gmail",
                1 to "Alice"
            )
        )

        // Split into 3 fragments
        val frag1 = fullResponse.copyOfRange(0, 8)
        val frag2 = fullResponse.copyOfRange(8, 20)
        val frag3 = fullResponse.copyOfRange(20, fullResponse.size)

        assertNull(assembler.onDataReceived(frag1))
        assertNull(assembler.onDataReceived(frag2))

        val notification = assembler.onDataReceived(frag3)
        assertNotNull(notification)
        assertEquals("com.google.Gmail", notification!!.appIdentifier)
        assertEquals("Alice", notification.title)
    }

    @Test
    fun `parse empty attribute values`() {
        val requestedAttrs = listOf(
            AncsConstants.ATTR_APP_IDENTIFIER,
            AncsConstants.ATTR_TITLE,
            AncsConstants.ATTR_SUBTITLE
        )

        assembler.expectNotificationAttributes(
            uid = 5,
            requestedAttributes = requestedAttrs,
            category = 0,
            flags = 0
        )

        val response = buildResponse(
            commandId = 0,
            uid = 5,
            attributes = listOf(
                0 to "com.app.test",
                1 to "",  // empty title
                2 to ""   // empty subtitle
            )
        )

        val notification = assembler.onDataReceived(response)
        assertNotNull(notification)
        assertEquals("", notification!!.title)
        assertEquals("", notification.subtitle)
    }

    @Test
    fun `fragment boundary in middle of length field`() {
        val requestedAttrs = listOf(
            AncsConstants.ATTR_APP_IDENTIFIER,
            AncsConstants.ATTR_TITLE
        )

        assembler.expectNotificationAttributes(uid = 1, requestedAttributes = requestedAttrs, category = 0, flags = 0)

        val fullResponse = buildResponse(0, 1, listOf(0 to "app", 1 to "Bob"))

        // Cut right in the middle of the second attribute's length field
        // Header(5) + attr0_id(1) + attr0_len(2) + "app"(3) + attr1_id(1) = 12
        // So byte 12 is the first byte of attr1's length
        val splitAt = 12
        val frag1 = fullResponse.copyOfRange(0, splitAt + 1) // includes first length byte
        val frag2 = fullResponse.copyOfRange(splitAt + 1, fullResponse.size)

        assertNull(assembler.onDataReceived(frag1))
        val notification = assembler.onDataReceived(frag2)
        assertNotNull(notification)
        assertEquals("Bob", notification!!.title)
    }

    @Test
    fun `fragment boundary right after attribute ID`() {
        val requestedAttrs = listOf(AncsConstants.ATTR_APP_IDENTIFIER, AncsConstants.ATTR_TITLE)
        assembler.expectNotificationAttributes(uid = 1, requestedAttributes = requestedAttrs, category = 0, flags = 0)

        val fullResponse = buildResponse(0, 1, listOf(0 to "app", 1 to "Bob"))
        // Header(5) + attr0 tuple(3 + 3) + attr1_id(1) = 12: no length byte in the first fragment
        val splitAt = 12

        assertNull(assembler.onDataReceived(fullResponse.copyOfRange(0, splitAt)))
        val notification = assembler.onDataReceived(fullResponse.copyOfRange(splitAt, fullResponse.size))
        assertNotNull(notification)
        assertEquals("app", notification!!.appIdentifier)
        assertEquals("Bob", notification.title)
    }

    @Test
    fun `every fragment boundary reassembles the same notification`() {
        val requestedAttrs = listOf(
            AncsConstants.ATTR_APP_IDENTIFIER,
            AncsConstants.ATTR_TITLE,
            AncsConstants.ATTR_SUBTITLE,
            AncsConstants.ATTR_MESSAGE
        )
        val fullResponse = buildResponse(
            0, 7, listOf(0 to "com.apple.MobileSMS", 1 to "Alice", 2 to "", 3 to "See you at 8")
        )

        for (splitAt in 1 until fullResponse.size) {
            val fresh = DataSourceAssembler()
            fresh.expectNotificationAttributes(uid = 7, requestedAttributes = requestedAttrs, category = 0, flags = 0)
            assertNull("split at $splitAt", fresh.onDataReceived(fullResponse.copyOfRange(0, splitAt)))
            val n = fresh.onDataReceived(fullResponse.copyOfRange(splitAt, fullResponse.size))
            assertNotNull("split at $splitAt", n)
            assertEquals("split at $splitAt", "com.apple.MobileSMS", n!!.appIdentifier)
            assertEquals("split at $splitAt", "Alice", n.title)
            assertEquals("split at $splitAt", "", n.subtitle)
            assertEquals("split at $splitAt", "See you at 8", n.message)
        }
    }

    @Test
    fun `reset clears state`() {
        assembler.expectNotificationAttributes(
            uid = 1,
            requestedAttributes = listOf(AncsConstants.ATTR_APP_IDENTIFIER),
            category = 0,
            flags = 0
        )

        // Send partial data
        assembler.onDataReceived(byteArrayOf(0x00, 0x01, 0x00, 0x00))

        // Reset
        assembler.reset()

        // New request should work fresh
        assembler.expectNotificationAttributes(
            uid = 2,
            requestedAttributes = listOf(AncsConstants.ATTR_APP_IDENTIFIER),
            category = 0,
            flags = 0
        )

        val response = buildResponse(0, 2, listOf(0 to "test"))
        val notification = assembler.onDataReceived(response)
        assertNotNull(notification)
        assertEquals(2L, notification!!.uid)
    }

    @Test
    fun `data without a pending request is ignored`() {
        assertNull(assembler.onDataReceived(byteArrayOf(0x00, 0x2A, 0x00, 0x00, 0x00)))
        assertNull(assembler.onDataReceived(buildResponse(0, 0x2A, listOf(0 to "app", 1 to "Bob"))))
    }

    @Test
    fun `a request for zero attributes never completes`() {
        assembler.expectNotificationAttributes(uid = 1, requestedAttributes = emptyList(), category = 0, flags = 0)
        assertNull(assembler.onDataReceived(buildResponse(0, 1, listOf(0 to "app"))))
    }

    @Test
    fun `a response for another uid is discarded and the expected one still completes`() {
        expectAppAndTitle(uid = 9)
        assertNull(assembler.onDataReceived(buildResponse(0, 8, listOf(0 to "stale", 1 to "Old"))))

        val n = assembler.onDataReceived(buildResponse(0, 9, listOf(0 to "app", 1 to "Bob")))
        assertEquals(9L, n!!.uid)
        assertEquals("Bob", n.title)
    }

    @Test
    fun `every fragment of a response for another uid is discarded`() {
        val stale = buildResponse(0, 8, listOf(0 to "com.apple.MobileSMS", 1 to "Old"))
        val expected = buildResponse(0, 9, listOf(0 to "app", 1 to "Bob"))
        for (splitAt in 1 until stale.size) {
            expectAppAndTitle(uid = 9)
            assertNull(assembler.onDataReceived(stale.copyOfRange(0, splitAt)))
            assertNull(assembler.onDataReceived(stale.copyOfRange(splitAt, stale.size)))
            val n = assembler.onDataReceived(expected)
            assertEquals("split at $splitAt", "Bob", n?.title)
        }
    }

    @Test
    fun `an unknown or unrequested command keeps the pending request`() {
        expectAppAndTitle(uid = 9)
        assertNull(assembler.onDataReceived(byteArrayOf(0x7F, 0x01, 0x02)))
        assertNull(assembler.onDataReceived(byteArrayOf(0x01, 0x61, 0x00, 0x00, 0x01, 0x00, 0x61)))

        val n = assembler.onDataReceived(buildResponse(0, 9, listOf(0 to "app", 1 to "Bob")))
        assertEquals("Bob", n?.title)
        assertEquals("app", n?.appIdentifier)
    }

    @Test
    fun `an oversized response is dropped instead of buffered`() {
        expectAppAndTitle(uid = 9)
        // Announces a 65535-byte attribute, then keeps sending
        assertNull(assembler.onDataReceived(byteArrayOf(0, 9, 0, 0, 0, 0, 0xFF.toByte(), 0xFF.toByte())))
        repeat(200) { assertNull(assembler.onDataReceived(ByteArray(500) { 0x41 })) }

        expectAppAndTitle(uid = 10)
        assertEquals("Bob", assembler.onDataReceived(buildResponse(0, 10, listOf(0 to "app", 1 to "Bob")))?.title)
    }

    @Test
    fun `an oversized response cannot complete`() {
        expectAppAndTitle(uid = 9)
        val huge = "A".repeat(60_000)
        assertNull(assembler.onDataReceived(buildResponse(0, 9, listOf(0 to "app", 1 to huge))))
    }

    private fun expectAppAndTitle(uid: Long) = assembler.expectNotificationAttributes(
        uid = uid,
        requestedAttributes = listOf(AncsConstants.ATTR_APP_IDENTIFIER, AncsConstants.ATTR_TITLE),
        category = 0,
        flags = 0
    )

    // Helper to build a raw ANCS Data Source response
    private fun buildResponse(
        commandId: Int,
        uid: Long,
        attributes: List<Pair<Int, String>>
    ): ByteArray {
        val buffer = ByteArrayOutputStream()

        // Command ID
        buffer.write(commandId)

        // NotificationUID (4 bytes LE)
        buffer.write((uid and 0xFF).toInt())
        buffer.write(((uid shr 8) and 0xFF).toInt())
        buffer.write(((uid shr 16) and 0xFF).toInt())
        buffer.write(((uid shr 24) and 0xFF).toInt())

        // Attribute tuples
        for ((attrId, value) in attributes) {
            val bytes = value.toByteArray(Charsets.UTF_8)
            buffer.write(attrId)
            buffer.write(bytes.size and 0xFF)
            buffer.write((bytes.size shr 8) and 0xFF)
            buffer.write(bytes)
        }

        return buffer.toByteArray()
    }
}
