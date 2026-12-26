package com.wearos.ancsbridge.ble

/**
 * What to do when a bonded device shows no ANCS service. Counts across the reconnections it
 * causes itself; only a found service or a connection asked for from outside starts it over.
 */
internal class AncsDiscoveryRetries {

    companion object {
        const val MAX_QUICK_RETRIES = 2
        private const val QUICK_RETRY_MS = 2_000L
        private const val INITIAL_BACKOFF_MS = 3_000L
        private const val MAX_BACKOFF_MS = 30_000L
    }

    private var attempts = 0

    /**
     * @param knownIPhone the device gave us an ANCS session before, so ANCS is only missing
     *   for now (iPhone just restarted, notification sharing off) and is worth waiting for.
     * @return delay before connecting again, or null to give up: not an iPhone.
     */
    fun onAncsMissing(knownIPhone: Boolean): Long? {
        if (attempts <= MAX_QUICK_RETRIES + 10) attempts++ // Past the cap the count no longer matters
        if (attempts <= MAX_QUICK_RETRIES) return QUICK_RETRY_MS
        if (!knownIPhone) return null
        return (INITIAL_BACKOFF_MS shl (attempts - MAX_QUICK_RETRIES - 1)).coerceAtMost(MAX_BACKOFF_MS)
    }

    fun reset() {
        attempts = 0
    }
}
