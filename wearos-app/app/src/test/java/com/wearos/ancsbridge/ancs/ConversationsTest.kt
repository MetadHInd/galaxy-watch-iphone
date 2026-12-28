package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.model.AncsNotification
import org.junit.Assert.*
import org.junit.Test

class ConversationsTest {
    private val chats = Conversations(keep = 3)
    private fun from(uid: Long, title: String, text: String = "text $uid", subtitle: String? = null, app: String = "net.whatsapp.WhatsApp") =
        AncsNotification(uid, app, null, title, subtitle, text, null, 4, 0, null, null)
    private fun add(uid: Long, title: String, subtitle: String? = null, time: Long = uid, app: String = "net.whatsapp.WhatsApp", hidden: Boolean = false) =
        from(uid, title, subtitle = subtitle, app = app).let { chats.add(it, it.message, time, hidden) }
    private val Conversations.Chat.texts get() = messages.map { it.text }

    @Test fun `messages of one person share a card, in order`() {
        val first = add(1, "Ana")
        val second = add(2, "Ana")
        assertSame(first, second)
        assertEquals(listOf("text 1", "text 2"), second.texts)
        assertEquals(2, second.latest.uid)
        assertNotEquals(first.card, add(3, "Luis").card)
        assertNotEquals("the same name in another app", first.card, add(4, "Ana", app = "com.apple.MobileSMS").card)
    }

    @Test fun `only the last ones stay`() {
        (1L..5L).forEach { add(it, "Ana") }
        assertEquals(listOf("text 3", "text 4", "text 5"), add(5, "Ana").texts)
    }

    @Test fun `a late one goes in its place and those of the same second as they came`() {
        add(1, "Ana", time = 10)
        add(2, "Ana", time = 20)
        assertEquals(listOf("text 1", "text 3", "text 2"), add(3, "Ana", time = 10).texts)
    }

    @Test fun `an edited message changes without moving`() {
        add(1, "Ana"); add(2, "Ana")
        val edited = from(1, "Ana", "fixed")
        assertEquals(listOf("fixed", "text 2"), chats.add(edited, edited.message, 1).texts)
    }

    @Test fun `groups keep who wrote each one`() {
        val chat = add(1, "Ana", subtitle = "Family")
        add(2, "Luis", subtitle = "Family")
        assertTrue(chat.isGroup)
        assertEquals("Family", chat.name)
        assertEquals(listOf("Ana", "Luis"), chat.messages.map { it.sender })
        assertNotEquals("Ana alone is another chat", chat.card, add(3, "Ana").card)
        assertEquals(Conversations.Place("Family", "Ana", true), Conversations.placeOf(from(4, "Ana @ Family")))
        assertEquals(Conversations.Place("a @ b", "a @ b", false), Conversations.placeOf(from(5, "a @ b", app = "com.apple.MobileSMS")))
    }

    @Test fun `read on the iPhone, only that one goes`() {
        add(1, "Ana"); add(2, "Ana")
        assertEquals(listOf("text 2"), chats.remove(1)!!.texts)
        assertNull(chats.remove(1))
        val empty = chats.remove(2)!!
        assertTrue(empty.messages.isEmpty())
        assertNull(chats[empty.card])
    }

    @Test fun `a dismissed card starts empty`() {
        val card = add(1, "Ana").card
        chats.drop(card)
        assertNull(chats.find(1))
        val again = add(2, "Ana")
        assertEquals(card, again.card)
        assertEquals(listOf("text 2"), again.texts)
    }

    @Test fun `a number the iPhone uses again belongs to the new message`() {
        add(1, "Ana", time = 1)
        add(1, "Luis", time = 9)
        assertEquals("Luis", chats.remove(1)!!.name)
        assertNull("Ana's stays", chats.remove(1))
        assertEquals(listOf("text 1", "text 1"), add(1, "Ana", time = 20).texts)
    }

    @Test fun `after a restart the card keeps what it shows`() {
        val note = from(7, "Ana")
        val chat = chats.add(note, note.message, 7) { listOf(Conversations.Message(null, "Ana", "before", 1)) }
        assertEquals(listOf("before", "text 7"), chat.texts)
    }

    @Test fun `lines without a number leave with the last one that has it`() {
        add(1, "Ana", time = 1)
        add(1, "Ana", time = 9)
        assertTrue(chats.remove(1)!!.messages.isEmpty())
        assertEquals(listOf("text 2"), add(2, "Ana").texts)
    }

    @Test fun `with hidden previews nothing piles up`() {
        add(1, "Ana")
        assertEquals(1, add(2, "Ana", hidden = true).messages.size)
    }
}
