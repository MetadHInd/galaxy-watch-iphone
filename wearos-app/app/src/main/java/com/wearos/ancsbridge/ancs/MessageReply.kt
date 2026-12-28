package com.wearos.ancsbridge.ancs

/**
 * A reply to a message, for the companion quick reply characteristic (B3):
 * `SOH app SOH sender SOH text`. The leading SOH tells it from a call's `name|reply`.
 * iOS lets no app send messages by itself, so the iPhone opens the chat with the text ready.
 */
internal object MessageReply {
    private const val SOH = '\u0001'

    /** Largest value an attribute can hold. */
    const val MAX_BYTES = 512
    private const val MAX_SENDER_BYTES = 120

    /** Apps whose chat the iPhone app can open with the text already written. */
    private val APPS = mapOf(
        "com.apple.MobileSMS" to "sms",
        "net.whatsapp.WhatsApp" to "wa",
        "net.whatsapp.WhatsAppSMB" to "wb"
    )

    /** The short name of the app for the iPhone, and the sender as it goes there. */
    fun code(appIdentifier: String): String? = APPS[appIdentifier]
    fun recipient(sender: String): String = fit(clean(sender), MAX_SENDER_BYTES)

    fun supports(appIdentifier: String): Boolean = appIdentifier in APPS

    /** Null when the app is not supported or the text is empty. A text that does not fit is cut. */
    fun build(appIdentifier: String, sender: String, text: String): String? {
        val app = APPS[appIdentifier] ?: return null
        val body = clean(text)
        if (body.isBlank()) return null
        val head = "$SOH$app$SOH${fit(clean(sender), MAX_SENDER_BYTES)}$SOH"
        return head + fit(body, MAX_BYTES - head.toByteArray().size)
    }

    private fun clean(value: String) = value.replace(SOH, ' ').replace('\u0000', ' ').trim()

    /** Cuts at a character boundary, never inside a surrogate pair. */
    private fun fit(value: String, maxBytes: Int): String {
        var size = 0
        var end = 0
        while (end < value.length) {
            val point = value.codePointAt(end)
            size += String(Character.toChars(point)).toByteArray().size
            if (size > maxBytes) break
            end += Character.charCount(point)
        }
        return value.substring(0, end)
    }
}
