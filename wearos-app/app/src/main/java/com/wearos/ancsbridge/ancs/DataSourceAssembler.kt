package com.wearos.ancsbridge.ancs

import android.util.Log
import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.model.AncsNotification
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Reassembles fragmented ANCS Data Source responses into complete notifications.
 *
 * ANCS responses can span multiple GATT notifications due to MTU limits.
 * This state machine accumulates bytes and parses attribute tuples incrementally.
 *
 * Response format for GetNotificationAttributes (Command 0):
 *   [0]    CommandID = 0x00
 *   [1-4]  NotificationUID (uint32 LE)
 *   [5+]   Attribute tuples: [AttrID(1)] [Length(2 LE)] [Data(Length bytes)]
 *
 * Only the response to the pending request is parsed. Anything else (no request pending,
 * another UID, another command) is discarded without losing the pending request.
 */
class DataSourceAssembler {

    companion object {
        private const val TAG = "DataSourceAssembler"

        /** Seven attributes of at most 255 bytes fit well below this. */
        private const val MAX_RESPONSE_BYTES = 4096
    }

    private enum class State {
        IDLE,
        READING_HEADER,
        READING_ATTRIBUTES
    }

    private var state = State.IDLE
    private val buffer = ByteArrayOutputStream()
    private var notificationUid: Long = 0

    /** How the pending response must start: CommandID + NotificationUID (uint32 LE). */
    private var expectedHeader = ByteArray(0)

    /** Something came for the pending response that cannot be its beginning. */
    var missedStart = false
        private set

    /** Bytes received for the pending response, header included. */
    private var responseBytes = 0

    // Parsed attributes
    private val attributes = mutableMapOf<Int, String>()

    // Expected attributes from the request (in order)
    private var expectedAttributes = listOf<Int>()
    private var currentAttrIndex = 0

    // Current attribute being read
    private var currentAttrId: Int = -1
    private var currentAttrLength: Int = -1
    private var currentAttrBytesRead: Int = 0
    private val currentAttrData = ByteArrayOutputStream()

    // Category and flags from the original NS event (set externally)
    private var categoryId: Int = 0
    private var eventFlags: Int = 0

    /**
     * Start expecting a GetNotificationAttributes response.
     *
     * @param uid The notification UID we requested attributes for
     * @param requestedAttributes The attribute IDs in the order we requested them
     * @param category The category ID from the original NS event
     * @param flags The event flags from the original NS event
     */
    fun expectNotificationAttributes(
        uid: Long,
        requestedAttributes: List<Int>,
        category: Int,
        flags: Int
    ) {
        reset()
        // Without attributes there is nothing to wait for: stay idle instead of completing empty
        if (requestedAttributes.isEmpty()) return
        notificationUid = uid
        expectedHeader = byteArrayOf(
            AncsConstants.COMMAND_GET_NOTIFICATION_ATTRIBUTES.toByte(),
            uid.toByte(), (uid shr 8).toByte(), (uid shr 16).toByte(), (uid shr 24).toByte()
        )
        expectedAttributes = requestedAttributes
        categoryId = category
        eventFlags = flags
        state = State.READING_HEADER
    }

    /**
     * Feed incoming Data Source bytes. Call this for each onCharacteristicChanged.
     *
     * @return A completed AncsNotification if all attributes have been parsed, null otherwise.
     */
    fun onDataReceived(data: ByteArray): AncsNotification? {
        if (state == State.IDLE) return null // Nothing requested, or a late response

        if (state == State.READING_HEADER && !matchesHeader(buffer.toByteArray() + data)) {
            // Late response to an earlier request. A response always starts its own packet,
            // so keep only this one, and only if it can start the expected response.
            Log.d(TAG, "Discarding unexpected data (${data.size} bytes)")
            buffer.reset()
            responseBytes = 0
            if (!matchesHeader(data)) {
                // A late response starts like one; the rest of a long one does not
                if (data.isNotEmpty() && data[0] != expectedHeader[0]) missedStart = true
                return null
            }
        }

        responseBytes += data.size
        if (responseBytes > MAX_RESPONSE_BYTES) {
            Log.w(TAG, "Response too long, dropped uid=$notificationUid")
            reset()
            return null
        }

        buffer.write(data)
        return tryParse()
    }

    /** True while [bytes] can be the beginning of the expected response. */
    private fun matchesHeader(bytes: ByteArray): Boolean =
        (0 until minOf(bytes.size, expectedHeader.size)).all { bytes[it] == expectedHeader[it] }

    private fun tryParse(): AncsNotification? {
        val bytes = buffer.toByteArray()
        var offset = 0

        // The header was already checked against the pending request
        if (state == State.READING_HEADER) {
            if (bytes.size < expectedHeader.size) return null // Need CommandID + UID
            offset = expectedHeader.size
            state = State.READING_ATTRIBUTES
        }

        // Parse attribute tuples
        while (state == State.READING_ATTRIBUTES && currentAttrIndex < expectedAttributes.size) {
            if (currentAttrId == -1) {
                // Start reading a new attribute only once its whole header (ID + 2-byte
                // length) is buffered. BLE can split a tuple anywhere; consuming the ID and
                // then waiting for the length dropped the ID from the buffer and parsed
                // the rest of the response out of step (empty title, garbage after it).
                if (bytes.size - offset < 3) break

                currentAttrId = bytes[offset].toInt() and 0xFF
                offset++

                currentAttrLength = readUInt16LE(bytes, offset)
                offset += 2
                currentAttrBytesRead = 0
                currentAttrData.reset()
            }

            // Read attribute data
            val remaining = currentAttrLength - currentAttrBytesRead
            val available = bytes.size - offset
            val toRead = minOf(remaining, available)

            if (toRead > 0) {
                currentAttrData.write(bytes, offset, toRead)
                currentAttrBytesRead += toRead
                offset += toRead
            }

            if (currentAttrBytesRead >= currentAttrLength) {
                // Attribute complete
                val value = currentAttrData.toString(Charsets.UTF_8.name())
                attributes[currentAttrId] = value
                Log.d(TAG, "Attribute $currentAttrId (${currentAttrLength} bytes)")

                currentAttrId = -1
                currentAttrLength = -1
                currentAttrBytesRead = 0
                currentAttrData.reset()
                currentAttrIndex++
            } else {
                // Need more data
                compactBuffer(bytes, offset)
                return null
            }
        }

        // Check if all attributes are parsed
        if (currentAttrIndex >= expectedAttributes.size) {
            val notification = buildNotification()
            reset()
            return notification
        }

        // Still need more data
        compactBuffer(bytes, offset)
        return null
    }

    private fun buildNotification(): AncsNotification {
        return AncsNotification(
            uid = notificationUid,
            appIdentifier = attributes[AncsConstants.ATTR_APP_IDENTIFIER] ?: "",
            appDisplayName = null, // Fetched separately via GetAppAttributes
            title = attributes[AncsConstants.ATTR_TITLE] ?: "",
            subtitle = attributes[AncsConstants.ATTR_SUBTITLE],
            message = attributes[AncsConstants.ATTR_MESSAGE] ?: "",
            date = attributes[AncsConstants.ATTR_DATE],
            categoryId = categoryId,
            eventFlags = eventFlags,
            positiveActionLabel = attributes[AncsConstants.ATTR_POSITIVE_ACTION_LABEL],
            negativeActionLabel = attributes[AncsConstants.ATTR_NEGATIVE_ACTION_LABEL]
        )
    }

    private fun compactBuffer(currentBytes: ByteArray, offset: Int) {
        buffer.reset()
        if (offset < currentBytes.size) {
            buffer.write(currentBytes, offset, currentBytes.size - offset)
        }
    }

    private fun readUInt16LE(data: ByteArray, offset: Int): Int {
        return (data[offset].toInt() and 0xFF) or
                ((data[offset + 1].toInt() and 0xFF) shl 8)
    }

    fun reset() {
        state = State.IDLE
        missedStart = false
        buffer.reset()
        notificationUid = 0
        expectedHeader = ByteArray(0)
        responseBytes = 0
        attributes.clear()
        expectedAttributes = emptyList()
        currentAttrIndex = 0
        currentAttrId = -1
        currentAttrLength = -1
        currentAttrBytesRead = 0
        currentAttrData.reset()
        categoryId = 0
        eventFlags = 0
    }
}
