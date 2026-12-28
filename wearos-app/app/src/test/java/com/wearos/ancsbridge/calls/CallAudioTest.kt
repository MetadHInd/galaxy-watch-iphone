package com.wearos.ancsbridge.calls

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CallAudioTest {

    @Test
    fun `headphones on the iPhone keep the call there`() {
        val audio = CallAudio { true }
        audio.rings()
        assertTrue(audio.waiting)
        assertFalse(audio.staysOnPhone)
        assertTrue(audio.heard(true))
        assertFalse(audio.waiting)
        assertTrue(audio.staysOnPhone)
    }

    @Test
    fun `without headphones the watch takes it`() {
        val audio = CallAudio { true }
        audio.rings()
        assertFalse(audio.heard(false))
        assertFalse(audio.waiting)
        assertFalse(audio.staysOnPhone)
    }

    @Test
    fun `an iPhone that cannot be asked changes nothing`() {
        val audio = CallAudio { false }
        audio.rings()
        assertFalse(audio.waiting)
        assertFalse(audio.staysOnPhone)
        assertFalse(audio.heard(true))
        assertFalse(audio.staysOnPhone)
    }

    @Test
    fun `each call asks again and forgets the last answer`() {
        var times = 0
        val audio = CallAudio { times++; true }
        audio.rings(); audio.heard(true)
        audio.rings()
        assertEquals(2, times)
        assertTrue(audio.waiting)
        assertFalse(audio.staysOnPhone)
    }

    @Test
    fun `answered on the iPhone it stays there, and nobody waits`() {
        val audio = CallAudio { true }
        audio.rings()
        audio.answeredOnPhone()
        assertFalse(audio.waiting)
        assertTrue(audio.staysOnPhone)
    }

    @Test
    fun `nothing is heard before the first call`() {
        assertFalse(CallAudio { true }.heard(true))
    }
}
