package com.wearos.ancsbridge.ancs

import org.junit.Assert.assertEquals
import org.junit.Test

class QuickReplyPayloadTest {

    @Test
    fun `an ordinary name is sent unchanged`() {
        assertEquals("Ana López|On my way", QuickReplyPayload.build("Ana López", "On my way"))
    }

    @Test
    fun `a separator in the name cannot move text into the reply`() {
        val payload = QuickReplyPayload.build("Ana | Work|2", "Call you later")
        // The iPhone splits on the first separator only
        assertEquals("Ana / Work/2", payload.substringBefore('|'))
        assertEquals("Call you later", payload.substringAfter('|'))
    }

    @Test
    fun `a separator in the reply text is kept`() {
        assertEquals("yes|no", QuickReplyPayload.build("Ana", "yes|no").substringAfter('|'))
    }
}
