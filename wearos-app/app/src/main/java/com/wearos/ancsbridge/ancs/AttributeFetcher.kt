package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.model.AncsEvent
import com.wearos.ancsbridge.model.AncsNotification
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One ANCS attribute request at a time: write the Control Point command, then wait until
 * its Data Source response is complete, so responses never overlap in the assembler.
 *
 * Call everything from the same thread (AncsService uses Main).
 */
internal class AttributeFetcher(
    private val assembler: DataSourceAssembler,
    private val timeoutMs: Long = RESPONSE_TIMEOUT_MS,
    private val write: suspend (ByteArray) -> Boolean
) {
    companion object {
        /** From the confirmed write to the last fragment. iPhones normally answer well under a second. */
        const val RESPONSE_TIMEOUT_MS = 5_000L

        /** With these every response fits in one packet. */
        const val SHORT_TEXT = 80
        const val SHORT_MESSAGE = 230
    }

    /** Completes with true once the response is whole, false when the link is gone. */
    private var pending: CompletableDeferred<Boolean>? = null

    /**
     * Android throws away any packet of more than 512 bytes, and with it the start of a long
     * response. A phone that sends them so big is asked for less from then on.
     */
    private var short = false

    /**
     * Returns when the next request may be sent: response complete, write failed, link lost
     * or timeout. The notification itself comes out of [onData].
     *
     * @return true if the response was completed.
     */
    suspend fun fetch(event: AncsEvent, requestedAttributes: List<Int>): Boolean {
        if (request(event, requestedAttributes)) return true
        if (short || !missedStart) return false
        short = true
        return request(event, requestedAttributes).also { short = it }
    }

    private var missedStart = false

    private suspend fun request(event: AncsEvent, requestedAttributes: List<Int>): Boolean {
        missedStart = false
        val response = CompletableDeferred<Boolean>()
        pending = response
        assembler.expectNotificationAttributes(
            uid = event.notificationUid,
            requestedAttributes = requestedAttributes,
            category = event.categoryId,
            flags = event.eventFlags
        )
        try {
            // Not under the timeout: the write may queue behind other GATT operations, and
            // the connection manager always completes it (its own timeout, or link closed).
            val written = write(
                ControlPointWriter.buildGetNotificationAttributes(
                    uid = event.notificationUid,
                    hasPositiveAction = event.hasPositiveAction,
                    hasNegativeAction = event.hasNegativeAction,
                    maxLength = if (short) SHORT_TEXT else AncsConstants.DEFAULT_MAX_ATTRIBUTE_LENGTH,
                    messageLength = if (short) SHORT_MESSAGE else AncsConstants.MAX_MESSAGE_LENGTH
                )
            )
            if (!written && !response.isCompleted) return false
            return withTimeoutOrNull(timeoutMs) { response.await() } ?: false
        } finally {
            pending = null
            missedStart = assembler.missedStart
            assembler.reset() // Whatever arrives late belongs to no request
        }
    }

    /** Feed Data Source bytes. @return the notification once its response is complete. */
    fun onData(data: ByteArray): AncsNotification? {
        val notification = assembler.onDataReceived(data) ?: return null
        pending?.complete(true)
        return notification
    }

    /** The response will never come: let the queue move on. */
    fun onLinkLost() {
        assembler.reset()
        pending?.complete(false)
    }
}
