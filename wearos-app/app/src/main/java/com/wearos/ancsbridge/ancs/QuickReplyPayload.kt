package com.wearos.ancsbridge.ancs

/** Companion quick reply write: "callerName|replyMessage". The iPhone splits on the first separator. */
internal object QuickReplyPayload {
    private const val SEPARATOR = '|'

    /** A separator inside the name would push part of it into the reply, so it is replaced. */
    fun build(callerName: String, reply: String): String =
        callerName.replace(SEPARATOR, '/') + SEPARATOR + reply
}
