package com.wearos.ancsbridge.ble

/**
 * Android can miss a Service Changed notice (seen in the first session after pairing) and keep
 * serving the old service list, so subscriptions go to handles that no longer exist. A new link
 * makes it read the list again. Asked for once until a subscription works, so it cannot loop.
 */
internal class StaleServiceList {

    companion object {
        const val ATT_INVALID_HANDLE = 0x01
    }

    private var relinked = false

    fun shouldRelink(status: Int): Boolean {
        if (status != ATT_INVALID_HANDLE || relinked) return false
        relinked = true
        return true
    }

    fun onSubscribed() {
        relinked = false
    }
}
