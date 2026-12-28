package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.model.AncsNotification

/**
 * The messages of each chat, so that they share one card on the watch instead of one each.
 * In memory only, and gone with the card. Main thread. Pure.
 */
internal class Conversations(private val keep: Int = ChatPage.KEEP) {
    /** [uid] is null once the iPhone gave that number to another one: it can no longer be taken off alone. */
    class Message(val uid: Long?, val sender: String, val text: String, val time: Long)

    class Chat(val card: Int, val app: String, val name: String, val isGroup: Boolean) {
        internal val lines = mutableListOf<Message>()
        val messages: List<Message> get() = lines
        /** The newest notification: its app, category and buttons are those of the card. */
        lateinit var latest: AncsNotification
            internal set
    }

    /** Who wrote, and where. */
    data class Place(val name: String, val sender: String, val isGroup: Boolean)

    private val chats = linkedMapOf<Int, Chat>()

    /** [earlier] gives the lines of a card this app no longer remembers, after a restart. */
    fun add(from: AncsNotification, text: String, time: Long, onlyNewest: Boolean = false, earlier: (Int) -> List<Message> = { emptyList() }): Chat {
        val place = placeOf(from)
        var card = cardOf(from.appIdentifier, place)
        while (chats[card]?.let { it.app != from.appIdentifier || it.name != place.name || it.isGroup != place.isGroup } == true) {
            card = FIRST_CARD + (card - FIRST_CARD + 1) % CARDS
        }
        val chat = chats.getOrPut(card) {
            Chat(card, from.appIdentifier, place.name, place.isGroup).also { if (!onlyNewest) it.lines += earlier(card) }
        }
        val message = Message(from.uid, place.sender, text, time)
        val known = chat.lines.indexOfFirst { it.uid == from.uid && it.time == time }
        if (known < 0) release(from.uid)
        when {
            onlyNewest -> { chat.lines.clear(); chat.lines += message }
            // Edited on the iPhone: same place, new text
            known >= 0 -> chat.lines[known] = message
            else -> {
                // The iPhone's clock has whole seconds: those of the same one stay as they came
                chat.lines.add(chat.lines.indexOfLast { it.time <= time } + 1, message)
                while (chat.lines.size > keep) chat.lines.removeAt(0)
            }
        }
        chat.latest = from
        return chat
    }

    fun find(uid: Long): Chat? = chats.values.firstOrNull { chat -> chat.lines.any { it.uid == uid } }

    /** Takes one message off. The chat it was in, maybe with nothing left, or null. */
    fun remove(uid: Long): Chat? {
        val chat = find(uid) ?: return null
        chat.lines.removeAll { it.uid == uid }
        // Lines without a number could never be taken off: they go with the last one that has it
        if (chat.lines.none { it.uid != null }) { chat.lines.clear(); chats.remove(chat.card) }
        return chat
    }

    operator fun get(card: Int): Chat? = chats[card]

    /** The card left the watch. */
    fun drop(card: Int) { chats.remove(card) }

    fun clear() = chats.clear()

    /** The iPhone may number again from the start after a reconnection: the number belongs to the new one. */
    private fun release(uid: Long) {
        for (chat in chats.values) chat.lines.replaceAll { if (it.uid == uid) Message(null, it.sender, it.text, it.time) else it }
    }

    companion object {
        /** Away from the cards of single notifications and their buttons. */
        const val FIRST_CARD = 3_000_000
        private const val CARDS = 400_000

        private val APPS = setOf(
            "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "net.whatsapp.WhatsAppSMB", "org.telegram.Telegram", "ph.telegra.Telegraph",
            "com.facebook.Messenger", "org.whispersystems.signal", "com.slack.Slack", "com.hammerandchisel.discord", "com.burbn.instagram",
            "com.microsoft.skype.teams"
        )

        fun covers(app: String): Boolean = app in APPS

        /** iOS names the group in the subtitle. WhatsApp also writes `sender @ group` as the title. */
        fun placeOf(from: AncsNotification): Place {
            val title = from.title.trim()
            val subtitle = from.subtitle?.trim().orEmpty()
            if (subtitle.isNotEmpty() && from.message.isNotBlank()) return Place(subtitle, title, true)
            val at = if (from.appIdentifier.startsWith("net.whatsapp.")) title.indexOf(" @ ") else -1
            return if (at > 0 && at + 3 < title.length) Place(title.substring(at + 3), title.substring(0, at), true) else Place(title, title, false)
        }

        /** The same for the same chat, also after a restart. */
        private fun cardOf(app: String, place: Place): Int =
            FIRST_CARD + Math.floorMod("$app\u001F${place.name}\u001F${place.isGroup}".hashCode(), CARDS)
    }
}
