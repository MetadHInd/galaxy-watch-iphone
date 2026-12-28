package com.wearos.ancsbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.rules.ExternalResource
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** The app's own English texts, for tests that run without Android. */
internal class RealWords : ExternalResource() {
    private val before = Say.read

    override fun before() {
        val texts = texts("values")
        val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
        Say.read = { id, with -> texts.getValue(names.getValue(id)).let { if (with.isEmpty()) it else it.format(*with) } }
    }

    override fun after() { Say.read = before }

    companion object {
        fun texts(folder: String): Map<String, String> {
            val nodes = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(File("src/main/res/$folder/strings.xml")).getElementsByTagName("string")
            return (0 until nodes.length).associate {
                nodes.item(it).attributes.getNamedItem("name").nodeValue to nodes.item(it).textContent.replace("\\n", "\n").replace("\\", "")
            }
        }
    }
}

class SayTest {
    private val english = RealWords.texts("values")
    private val spanish = RealWords.texts("values-es")

    @Test fun `every text is also in Spanish`() {
        assertEquals(emptySet<String>(), english.keys - spanish.keys)
        assertEquals(emptySet<String>(), spanish.keys - english.keys)
        assertTrue(spanish.values.none(String::isBlank))
    }

    @Test fun `both languages take the same data`() {
        val data = Regex("%\\d\\$,?[sd]")
        english.forEach { (name, text) ->
            assertEquals(name, data.findAll(text).map { it.value }.sorted().toList(), data.findAll(spanish.getValue(name)).map { it.value }.sorted().toList())
        }
    }
}
