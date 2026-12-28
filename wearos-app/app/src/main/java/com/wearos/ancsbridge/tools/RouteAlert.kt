package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.say
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.wear.ongoing.OngoingActivity
import com.wearos.ancsbridge.AncsApplication
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.ui.MainActivity

/**
 * Offers a route from the iPhone. Android does not let a background app open Google Maps by itself,
 * so this is an alert that opens it when tapped, or at once when the screen is off.
 */
internal object RouteAlert {
    private const val ID = 997
    private const val TURN_MS = 8_000L
    private const val MAPS = "com.google.android.apps.maps"

    /** Opens the guide at once when Android allows it, and leaves a card that opens it always. */
    fun showGuide(context: Context, guide: WatchGuide) {
        val open = Intent(context, MainActivity::class.java).putExtra(ToolsPages.EXTRA_PAGE, ToolsPages.PAGE_GUIDE)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        runCatching { context.startActivity(open) }
        val pending = PendingIntent.getActivity(context, ID + 1, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val alert = NotificationCompat.Builder(context, AncsApplication.CHANNEL_OTHER)
            .setSmallIcon(R.drawable.ic_location)
            .setContentTitle(say(R.string.route_alert))
            .setContentText(say(R.string.route_alert_text, guide.time(), guide.distance(guide.left)))
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setContentIntent(pending)
            .setFullScreenIntent(pending, true)
            .setOngoing(true)
        // The icon on the watch face that brings the route back
        OngoingActivity.Builder(context, ID, alert).setStaticIcon(R.drawable.ic_location).setTouchIntent(pending).build().apply(context)
        context.getSystemService(NotificationManager::class.java).notify(ID, alert.build())
    }

    /** A screen that was off shows the turn when it is near, in silence. The wrist feels it when it is time. */
    fun announce(context: Context, guide: WatchGuide, kind: TurnBuzz.Kind) {
        buzz(context, kind, guide)
        val power = context.getSystemService(PowerManager::class.java)
        if (power.isInteractive) return
        @Suppress("DEPRECATION")
        power.newWakeLock(PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP, "wearbridge:turn").acquire(TURN_MS)
        showGuide(context, guide)
    }

    fun hide(context: Context) = context.getSystemService(NotificationManager::class.java).cancel(ID)

    private fun buzz(context: Context, kind: TurnBuzz.Kind, guide: WatchGuide) {
        val pattern = TurnBuzz.pattern(kind, guide.turn, guide.fast) ?: return
        // As an alarm: Android may drop other vibrations of an app that is not on the screen
        context.getSystemService(VibratorManager::class.java).defaultVibrator.vibrate(
            VibrationEffect.createWaveform(pattern, -1), VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM)
        )
    }

    /** False when the watch has no Google Maps to open the route with. */
    fun show(context: Context, route: Route): Boolean {
        val open = Intent(Intent.ACTION_VIEW, Uri.parse(route.navigationUri())).setPackage(MAPS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (open.resolveActivity(context.packageManager) == null) return false
        val pending = PendingIntent.getActivity(context, ID, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val alert = NotificationCompat.Builder(context, AncsApplication.CHANNEL_OTHER)
            .setSmallIcon(R.drawable.ic_location)
            .setContentTitle(say(R.string.route_alert))
            .setContentText(say(R.string.route_alert_maps))
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .setFullScreenIntent(pending, true)
            .addAction(R.drawable.ic_location, say(R.string.route_start), pending)
            .build()
        context.getSystemService(NotificationManager::class.java).notify(ID, alert)
        return true
    }
}
