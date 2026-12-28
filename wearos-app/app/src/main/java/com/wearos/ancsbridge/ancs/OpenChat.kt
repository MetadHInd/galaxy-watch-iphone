package com.wearos.ancsbridge.ancs

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** The chat being read on its own screen. In memory only: never written, never logged. Main thread. */
internal data class ChatPage(
    val card: Int, val app: String, val name: String, val isGroup: Boolean,
    /** The title of the newest one: how the iPhone finds who to answer. */
    val answerTo: String,
    val lines: List<Conversations.Message>,
    /** Which opening this is: the screen of an earlier one must not close it. */
    val turn: Int = 0
) {
    /** Messages in a row from the same person, under one name. */
    class Run(val sender: String, val lines: List<Conversations.Message>)

    val runs: List<Run> get() {
        val runs = mutableListOf<Run>()
        for (line in lines) {
            val last = runs.lastOrNull()
            if (last != null && last.sender == line.sender) runs[runs.lastIndex] = Run(last.sender, last.lines + line)
            else runs += Run(line.sender, listOf(line))
        }
        return runs
    }

    /** One more, or the same one edited on the iPhone. */
    fun with(line: Conversations.Message, answerTo: String): ChatPage {
        val known = lines.indexOfFirst { it.uid != null && it.uid == line.uid && it.time == line.time }
        return copy(answerTo = answerTo, lines = if (known >= 0) lines.toMutableList().also { it[known] = line } else (lines + line).takeLast(KEEP))
    }

    companion object {
        /** As many as a chat keeps. */
        const val KEEP = 60
        var open by mutableStateOf<ChatPage?>(null)
        private var turns = 0

        /** The chat already on the screen has what came since: opened again, it stays whole. */
        fun show(page: ChatPage?) {
            open = (open?.takeIf { it.card == page?.card } ?: page)?.copy(turn = ++turns)
        }

        /** The card of the chat that was closed, or null when another one took its place. */
        fun close(turn: Int): Int? = open?.takeIf { it.turn == turn }?.card?.also { open = null }
    }
}
