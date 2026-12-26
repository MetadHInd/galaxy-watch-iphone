package com.wearos.ancsbridge.ancs

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageReplyTest {

    @Test
    fun `carries app, sender and text`() {
        assertEquals("\u0001wa\u0001Ana | Trabajo\u0001Ya voy 🎉", MessageReply.build("net.whatsapp.WhatsApp", "Ana | Trabajo", " Ya voy 🎉 "))
        assertEquals("\u0001sms\u0001+57 300\u0001ok", MessageReply.build("com.apple.MobileSMS", "+57 300", "ok"))
    }

    @Test
    fun `a separator in the text cannot forge fields`() {
        assertEquals(3, MessageReply.build("com.apple.MobileSMS", "a\u0001b", "c\u0001d")!!.count { it == '\u0001' })
    }

    @Test
    fun `other apps and empty texts have no reply`() {
        assertFalse(MessageReply.supports("com.apple.mobilemail"))
        assertNull(MessageReply.build("com.apple.mobilemail", "a", "b"))
        assertNull(MessageReply.build("com.apple.MobileSMS", "a", "  \u0001 "))
    }

    @Test
    fun `a long reply is cut to one attribute without breaking a character`() {
        val payload = MessageReply.build("net.whatsapp.WhatsApp", "ñ".repeat(300), "🎉".repeat(300))!!
        val bytes = payload.toByteArray()
        assertTrue(bytes.size in 500..MessageReply.MAX_BYTES)
        assertEquals(payload, String(bytes, Charsets.UTF_8))
        assertTrue(payload.endsWith("🎉"))
    }
}
