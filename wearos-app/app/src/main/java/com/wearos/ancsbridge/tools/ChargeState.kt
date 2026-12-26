package com.wearos.ancsbridge.tools

import android.os.BatteryManager
import kotlin.math.abs

/** CHARGE payload: how the battery is being filled. [minutes] is null while Android does not know. Pure. */
internal data class ChargeState(val kind: Int, val minutes: Int?) {
    fun payload(): ByteArray = (minutes ?: UNKNOWN).let { byteArrayOf(kind.toByte(), it.toByte(), (it shr 8).toByte()) }

    /** Each message wakes the radio: a minute more or less can wait. */
    fun isNews(before: ChargeState?): Boolean =
        before == null || before.kind != kind || (before.minutes == null) != (minutes == null) || abs((before.minutes ?: 0) - (minutes ?: 0)) >= 3

    companion object {
        const val IDLE = 0
        const val CHARGING = 1
        const val FULL = 2
        private const val UNKNOWN = 0xFFFF
        private const val MAX_MINUTES = 24 * 60

        fun of(status: Int, millis: Long): ChargeState = when (status) {
            BatteryManager.BATTERY_STATUS_CHARGING ->
                ChargeState(CHARGING, ((millis + 59_999) / 60_000).toInt().takeIf { millis > 0 && it <= MAX_MINUTES })
            BatteryManager.BATTERY_STATUS_FULL -> ChargeState(FULL, null)
            else -> ChargeState(IDLE, null)
        }
    }
}
