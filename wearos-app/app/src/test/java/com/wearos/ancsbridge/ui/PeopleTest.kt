package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.tools.WatchTools.Contact
import org.junit.Assert.assertEquals
import org.junit.Test

class PeopleTest {
    private val people = People.of(listOf(
        Contact("Zoe", "9"), Contact("Álvaro Ruiz", "+57 300 111"), Contact("ana", "2"), Contact("ana", "3"),
        Contact("1 Taxi", "4"), Contact("Ana", "5")))

    @Test fun `everyone once, in order, with all their numbers`() {
        assertEquals(listOf("Álvaro Ruiz", "ana", "Ana", "Zoe", "1 Taxi"), people.map { it.name })
        assertEquals(listOf("2", "3"), people[1].numbers)
    }

    @Test fun `letters head the list and the rest goes last`() {
        assertEquals(listOf('A', 'Z', '#'), People.rows(people).filterIsInstance<PeopleRow.Letter>().map { it.letter })
        assertEquals(8, People.rows(people).size)
    }

    @Test fun `search ignores accents and finds numbers`() {
        assertEquals(listOf("Álvaro Ruiz"), People.find(people, "alvaro").map { it.name })
        assertEquals(listOf("Álvaro Ruiz"), People.find(people, "300111").map { it.name })
        assertEquals(emptyList<Person>(), People.find(people, "nobody"))
    }

    @Test fun `initials like the iPhone`() {
        assertEquals("ÁR", People.initials("Álvaro de la Ruiz"))
        assertEquals("A", People.initials("ana"))
        assertEquals("T", People.initials("1 Taxi"))
        assertEquals("", People.initials("123"))
    }
}
