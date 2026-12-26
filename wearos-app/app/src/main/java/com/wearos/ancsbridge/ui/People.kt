package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.tools.WatchTools
import java.text.Normalizer

/** One person of the address book with all their numbers. */
internal data class Person(val name: String, val numbers: List<String>)

/** The list as the iPhone shows it: a letter, then the people under it. */
internal sealed interface PeopleRow {
    data class Letter(val letter: Char) : PeopleRow
    data class Entry(val person: Person) : PeopleRow
}

internal object People {
    private val marks = Regex("\\p{Mn}+")

    fun plain(text: String): String = Normalizer.normalize(text.trim(), Normalizer.Form.NFD).replace(marks, "").lowercase()

    /** First letter without accents, or '#', which goes last. */
    fun letter(name: String): Char = plain(name).firstOrNull()?.uppercaseChar()?.takeIf { it in 'A'..'Z' } ?: '#'

    /** Up to two letters, like the iPhone's circles. Empty when the name has none. */
    fun initials(name: String): String = name.trim().split(' ').filter { it.firstOrNull()?.isLetter() == true }
        .let { words -> if (words.size > 1) listOf(words.first(), words.last()) else words }
        .joinToString("") { it.first().uppercase() }

    fun of(contacts: List<WatchTools.Contact>): List<Person> = contacts.groupBy { it.name }
        .map { (name, all) -> Person(name, all.map { it.number }.distinct()) }
        .map { Triple(letter(it.name) == '#', plain(it.name), it) }
        .sortedWith(compareBy({ it.first }, { it.second })).map { it.third }

    /** By part of the name, or by the digits of a number. */
    fun find(people: List<Person>, text: String): List<Person> {
        val name = plain(text)
        val digits = text.filter(Char::isDigit)
        return people.filter { person ->
            plain(person.name).contains(name) ||
                (digits.length > 2 && person.numbers.any { it.filter(Char::isDigit).contains(digits) })
        }
    }

    fun rows(people: List<Person>): List<PeopleRow> = buildList {
        var last: Char? = null
        for (person in people) {
            val letter = letter(person.name)
            if (letter != last) add(PeopleRow.Letter(letter))
            last = letter
            add(PeopleRow.Entry(person))
        }
    }
}
