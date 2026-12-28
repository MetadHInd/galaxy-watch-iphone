package com.wearos.ancsbridge.ancs

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.app.RemoteInput

/**
 * Receives notification action button presses (positive/negative)
 * and forwards them to AncsService for Control Point writing.
 */
class NotificationActionReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "NotifActionReceiver"
        const val ACTION_POSITIVE = "com.wearos.ancsbridge.ACTION_POSITIVE"
        const val ACTION_NEGATIVE = "com.wearos.ancsbridge.ACTION_NEGATIVE"
        const val ACTION_LOCAL_DISMISS = "com.wearos.ancsbridge.LOCAL_DISMISS"
        /** Opens the screen of a chat. */
        const val ACTION_OPEN_CHAT = "com.wearos.ancsbridge.OPEN_CHAT"
        const val ACTION_REPLY = "com.wearos.ancsbridge.REPLY"
        const val EXTRA_NOTIFICATION_UID = "notification_uid"
        /** Id of the card on the watch: one card may hold several notifications. */
        const val EXTRA_CARD = "card"
        const val EXTRA_APP = "app"
        const val EXTRA_SENDER = "sender"
        const val KEY_REPLY = "reply"

        /**
         * Intent for a notification action button. It names this receiver explicitly:
         * the receiver is declared without an intent filter, so an implicit intent
         * (action + package only) matches nothing and the button silently does nothing.
         */
        fun intent(context: Context, action: String, notificationUid: Long, card: Int): Intent =
            Intent(context, NotificationActionReceiver::class.java)
                .setAction(action)
                .putExtra(EXTRA_NOTIFICATION_UID, notificationUid)
                .putExtra(EXTRA_CARD, card)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val uid = intent.getLongExtra(EXTRA_NOTIFICATION_UID, -1)
        if (uid == -1L) {
            Log.w(TAG, "No notification UID in intent")
            return
        }

        if (intent.action == ACTION_LOCAL_DISMISS) {
            // A swipe only updates local grouping. Never start a service or write ANCS.
            AncsService.onLocalDismiss(intent.getIntExtra(EXTRA_CARD, 0))
            return
        }
        if (intent.action == ACTION_REPLY) {
            val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(KEY_REPLY)?.toString().orEmpty()
            val payload = MessageReply.build(intent.getStringExtra(EXTRA_APP).orEmpty(), intent.getStringExtra(EXTRA_SENDER).orEmpty(), text) ?: return
            context.startService(Intent(context, AncsService::class.java).apply {
                action = AncsService.ACTION_SEND_MESSAGE_REPLY
                putExtra(EXTRA_CARD, intent.getIntExtra(EXTRA_CARD, 0))
                putExtra(AncsService.EXTRA_QUICK_REPLY_TEXT, payload)
            })
            return
        }
        val actionId = when (intent.action) {
            ACTION_POSITIVE -> 0
            ACTION_NEGATIVE -> 1
            else -> {
                Log.w(TAG, "Unknown action: ${intent.action}")
                return
            }
        }

        Log.d(TAG, "Notification action: uid=$uid actionId=$actionId")

        // Forward to service
        val serviceIntent = Intent(context, AncsService::class.java).apply {
            action = AncsService.ACTION_PERFORM_NOTIFICATION_ACTION
            putExtra(EXTRA_NOTIFICATION_UID, uid)
            putExtra(EXTRA_CARD, intent.getIntExtra(EXTRA_CARD, 0))
            putExtra(AncsService.EXTRA_ACTION_ID, actionId)
        }
        context.startService(serviceIntent)
    }
}
