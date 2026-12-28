package com.wearos.ancsbridge.ancs

import org.junit.Assert.assertEquals
import org.junit.Test

class ChatPageTest {
    private fun line(uid: Long?, sender: String, text: String, time: Long = uid ?: 0) = Conversations.Message(uid, sender, text, time)
    private fun page(vararg lines: Conversations.Message) = ChatPage(1, "net.whatsapp.WhatsApp", "Familia", true, "Ana", lines.toList())

    @Test fun `messages in a row from one person go under one name`() {
        val runs = page(line(1, "Ana", "a"), line(2, "Ana", "b"), line(3, "Luis", "c"), line(4, "Ana", "d")).runs
        assertEquals(listOf("Ana", "Luis", "Ana"), runs.map { it.sender })
        assertEquals(listOf("a", "b"), runs[0].lines.map { it.text })
    }

    @Test fun `a new one goes at the end`() {
        val page = page(line(1, "Ana", "a")).with(line(2, "Luis", "b"), "Luis")
        assertEquals(listOf("a", "b"), page.lines.map { it.text })
        assertEquals("Luis", page.answerTo)
    }

    @Test fun `an edited one keeps its place`() =
        assertEquals(listOf("A", "b"), page(line(1, "Ana", "a"), line(2, "Ana", "b")).with(line(1, "Ana", "A"), "Ana").lines.map { it.text })

    @Test fun `lines without a number are never taken for one another`() =
        assertEquals(2, page(line(null, "Ana", "a")).with(line(null, "Ana", "b"), "Ana").lines.size)

    @Test fun `the screen of an earlier chat does not close the one opened after it`() {
        ChatPage.open = null
        ChatPage.show(page(line(1, "Ana", "a")))
        val first = ChatPage.open!!.turn
        ChatPage.show(page(line(2, "Luis", "b")).copy(card = 2))
        assertEquals(null, ChatPage.close(first))
        assertEquals(2, ChatPage.close(ChatPage.open!!.turn))
        assertEquals(null, ChatPage.open)
    }

    @Test fun `opened again it keeps what was being read`() {
        ChatPage.open = null
        ChatPage.show(page(line(1, "Ana", "a"), line(2, "Ana", "b")))
        ChatPage.show(page(line(2, "Ana", "b")))
        assertEquals(2, ChatPage.open!!.lines.size)
        ChatPage.open = null
    }

    @Test fun `the oldest leave when there are too many`() {
        var page = page()
        for (uid in 1L..70L) page = page.with(line(uid, "Ana", "$uid"), "Ana")
        assertEquals(ChatPage.KEEP, page.lines.size)
        assertEquals("70", page.lines.last().text)
    }
}
