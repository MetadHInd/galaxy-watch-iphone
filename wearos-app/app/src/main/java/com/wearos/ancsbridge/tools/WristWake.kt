package com.wearos.ancsbridge.tools

import android.content.Context
import android.provider.Settings
import android.util.Log

/**
 * During a trip the arm moves all the time, and each move would light the screen: raising the wrist rests until the end.
 * The buttons and the turns still light it. Pure.
 */
internal class WristWake(private val watch: Watch) {
    interface Watch {
        /** Null when it cannot be read: a Galaxy Watch hides it, though it lets it be changed. Then it counts as on. */
        var raiseToWake: Boolean?
        /** This app turned it off and has to put it back. It outlives the app. */
        var owed: Boolean
    }

    fun rest() {
        if (watch.owed || watch.raiseToWake == false) return
        // Noted first: if the app dies in between, it is put back all the same
        watch.owed = true
        watch.raiseToWake = false
    }

    fun putBack() {
        if (!watch.owed) return
        if (watch.raiseToWake != true) watch.raiseToWake = true
        watch.owed = false
    }
}

/** Needs WRITE_SECURE_SETTINGS, granted once from the Mac (scripts/instalar-reloj.sh). Without it nothing changes. */
internal class WristSetting(private val context: Context) : WristWake.Watch {
    private val notes = context.getSharedPreferences("guide", Context.MODE_PRIVATE)

    override var raiseToWake: Boolean?
        get() = runCatching { Settings.Global.getInt(context.contentResolver, KEY) == 1 }.getOrNull()
        set(value) {
            runCatching { check(Settings.Global.putInt(context.contentResolver, KEY, if (value == true) 1 else 0)) }
                .onFailure { Log.w(TAG, "Cannot be changed: ${it.javaClass.simpleName}") }
        }

    override var owed: Boolean
        get() = notes.getBoolean("wrist_owed", false)
        set(value) { notes.edit().putBoolean("wrist_owed", value).commit() }

    private companion object {
        const val TAG = "WristWake"
        const val KEY = "ambient_tilt_to_wake"
    }
}
