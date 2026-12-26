package com.wearos.ancsbridge.calls

import com.wearos.ancsbridge.calls.CallAnswering.Route
import org.junit.Assert.assertEquals
import org.junit.Test

class CallAnsweringTest {

    private class FakePhone(val call: Boolean, val works: Boolean = true) : WatchPhone {
        val asked = mutableListOf<String>()
        override fun hasCall() = call
        override fun answer(): Boolean { asked += "answer"; return works }
        override fun end(): Boolean { asked += "end"; return works }
        override fun dial(number: String) = works
    }

    @Test
    fun `a call on the hands-free link is answered on the watch`() {
        val phone = FakePhone(call = true)
        assertEquals(Route.WATCH, CallAnswering(phone).answer())
        assertEquals(listOf("answer"), phone.asked)
    }

    @Test
    fun `without the link the iPhone answers`() {
        val phone = FakePhone(call = false)
        assertEquals(Route.IPHONE, CallAnswering(phone).answer())
        assertEquals(Route.IPHONE, CallAnswering(phone).decline())
        assertEquals(emptyList<String>(), phone.asked)
    }

    @Test
    fun `a refused request falls back to the iPhone`() {
        val answering = CallAnswering(FakePhone(call = true, works = false))
        assertEquals(Route.IPHONE, answering.answer())
        assertEquals(Route.IPHONE, answering.decline())
    }
}
