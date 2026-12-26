package com.wearos.ancsbridge.privacy

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** Source-level guards for what must never leave the app: log contents and backups. */
class PrivacyRulesTest {

    // Gradle runs unit tests from the module directory.
    private val main = File("src/main")

    @Test
    fun `log calls carry no notification content, names, addresses or trigger payloads`() {
        val forbidden = Regex(
            """\.address\b|\.name\b|\bname\b\s*[}"]|\${'$'}name\b|\${'$'}value\b|payload\b|advertisedName|callerName|\.title\b|\.artist\b|\.subtitle\b"""
        )
        val calls = File(main, "java").walkTopDown().filter { it.extension == "kt" }.flatMap { file ->
            file.readLines().mapIndexed { i, line -> "${file.name}:${i + 1} ${line.trim()}" }
        }.filter { Regex("""\bLog\.[a-z]+\(""").containsMatchIn(it) }.toList()

        assertTrue("source scan found no log calls", calls.size > 50)
        assertEquals(emptyList<String>(), calls.filter { forbidden.containsMatchIn(it) })
    }

    @Test
    fun `trigger errors are logged by type because their message can carry the URI`() {
        val source = File(main, "java/com/wearos/ancsbridge/health/RemoteTriggerManager.kt").readLines()
        assertEquals(emptyList<String>(), source.filter { "Log." in it && "e.message" in it })
    }

    @Test
    fun `backup is off and both extraction paths exclude every database and preference`() {
        val manifest = parse("AndroidManifest.xml")
        val app = manifest.getElementsByTagName("application").item(0) as Element
        assertEquals("false", app.getAttribute("android:allowBackup"))

        val rules = parse("res/xml/data_extraction_rules.xml")
        for (section in listOf("cloud-backup", "device-transfer")) {
            val excludes = (rules.getElementsByTagName(section).item(0) as Element).getElementsByTagName("exclude")
            val whole = (0 until excludes.length).map { excludes.item(it) as Element }
                .filter { it.getAttribute("path") == "./" }.map { it.getAttribute("domain") }.toSet()
            assertTrue("$section excludes $whole", whole.containsAll(setOf("database", "sharedpref")))
        }
    }

    private fun parse(path: String): Element =
        DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(main, path)).documentElement
}
