package com.wearos.ancsbridge.ancs

import android.app.ForegroundServiceStartNotAllowedException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.util.Log
import com.wearos.ancsbridge.ui.canStartBridge

/**
 * Restarts AncsService after device boot if a bonded iPhone exists, and
 * after the app is updated (Android does not restart sticky services on
 * package replace — without this the watch side sat dead after every
 * `adb install -r`).
 */
class BootReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "BootReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val isBoot = intent.action == Intent.ACTION_BOOT_COMPLETED
        val isSelfReplaced = intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        if (isBoot || isSelfReplaced) {
            if (!canStartBridge { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) return
            Log.i(TAG, "Starting AncsService (${intent.action})")
            val serviceIntent = Intent(context, AncsService::class.java).apply {
                action = AncsService.ACTION_RECONNECT
            }
            try {
                context.startForegroundService(serviceIntent)
            } catch (e: ForegroundServiceStartNotAllowedException) {
                // Android 15+ also sends BOOT_COMPLETED when the app is opened after a force stop,
                // without the exemption of a real boot. If another screen (charging) covers the app
                // by then, this throws; MainActivity starts the service itself once it is visible.
                Log.w(TAG, "Not allowed to start now; the app will start the service when opened")
            }
        }
    }
}
