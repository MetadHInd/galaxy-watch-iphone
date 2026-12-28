package com.wearos.ancsbridge

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.ancs.AppHaptic

class AncsApplication : Application() {

    override fun onCreate() {
        super.onCreate()
        Say.app = this
        com.wearos.ancsbridge.voice.VoiceReply.clean(this)
        createNotificationChannels()
    }

    private fun createNotificationChannels() {
        val manager = getSystemService(NotificationManager::class.java)

        // Delete ALL old channel versions so settings take effect.
        // Android caches channel settings permanently once created.
        val oldVersions = listOf("", "_v2", "_v3", "_v4", "_v5", "_v6")
        val channelNames = listOf(
            "ancs_service", "ancs_incoming_call", "ancs_messages",
            "ancs_email", "ancs_social", "ancs_schedule", "ancs_other"
        )
        for (v in oldVersions) {
            for (name in channelNames) {
                manager.deleteNotificationChannel("$name$v")
            }
        }

        // Channels use system defaults for vibration and sound — this ensures
        // the app respects the user's watch-level vibration/sound settings and
        // gets proper heads-up/overlay display. No manual overrides.
        val channels = listOf(
            NotificationChannel(
                CHANNEL_SERVICE,
                say(R.string.channel_service),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = say(R.string.channel_service_about)
            },

            NotificationChannel(
                CHANNEL_INCOMING_CALL,
                say(R.string.channel_calls),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_calls_about)
                setBypassDnd(true)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },

            NotificationChannel(
                CHANNEL_MESSAGES,
                say(R.string.channel_messages),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_messages_about)
            },

            NotificationChannel(
                CHANNEL_EMAIL,
                say(R.string.channel_email),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_email_about)
            },

            NotificationChannel(
                CHANNEL_SOCIAL,
                say(R.string.channel_social),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_social_about)
            },

            NotificationChannel(
                CHANNEL_SCHEDULE,
                say(R.string.channel_schedule),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_schedule_about)
                setBypassDnd(true)
            },

            NotificationChannel(
                CHANNEL_MEDIA,
                say(R.string.channel_music),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = say(R.string.channel_music_about)
            },

            NotificationChannel(
                CHANNEL_OTHER,
                say(R.string.channel_other),
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = say(R.string.channel_other_about)
            }
        )

        channels.forEach { manager.createNotificationChannel(it) }
    }

    companion object {
        // Channel IDs are versioned — bump the suffix when changing channel settings
        // because Android caches channel settings permanently once created.
        private const val CHANNEL_VERSION = "v7"
        const val CHANNEL_SERVICE = "ancs_service_$CHANNEL_VERSION"
        const val CHANNEL_INCOMING_CALL = "ancs_incoming_call_$CHANNEL_VERSION"
        const val CHANNEL_MESSAGES = "ancs_messages_$CHANNEL_VERSION"
        const val CHANNEL_EMAIL = "ancs_email_$CHANNEL_VERSION"
        const val CHANNEL_SOCIAL = "ancs_social_$CHANNEL_VERSION"
        const val CHANNEL_SCHEDULE = "ancs_schedule_$CHANNEL_VERSION"
        const val CHANNEL_OTHER = "ancs_other_$CHANNEL_VERSION"
        const val CHANNEL_MEDIA = "ancs_media_$CHANNEL_VERSION"

        // Android 8+ controls notification vibration at channel level. Create at
        // most three additional channels per category, never one per app or alert.
        fun hapticChannel(manager: NotificationManager, baseId: String, profile: AppHaptic): String {
            if (profile == AppHaptic.DEFAULT) return baseId
            val base = manager.getNotificationChannel(baseId) ?: return baseId
            if (base.importance == NotificationManager.IMPORTANCE_NONE) return baseId
            val id = "${baseId}_${profile.name.lowercase()}"
            val channel = manager.getNotificationChannel(id) ?: NotificationChannel(
                id, "${base.name} · ${profile.name.lowercase()}", base.importance
            ).apply {
                setSound(base.sound, base.audioAttributes)
                lockscreenVisibility = base.lockscreenVisibility
                setShowBadge(base.canShowBadge())
                when (profile) {
                    AppHaptic.SHORT -> vibrationPattern = longArrayOf(0, 65)
                    AppHaptic.DOUBLE -> vibrationPattern = longArrayOf(0, 65, 90, 65)
                    AppHaptic.OFF -> enableVibration(false)
                    AppHaptic.DEFAULT -> Unit
                }
            }.also(manager::createNotificationChannel)
            // A variant cannot be edited in place. Fall back if its category's
            // current privacy, sound or importance settings no longer match.
            if (channel.importance == NotificationManager.IMPORTANCE_NONE) return id
            if (channel.importance > base.importance || channel.sound != base.sound ||
                channel.lockscreenVisibility != base.lockscreenVisibility ||
                (channel.canBypassDnd() && !base.canBypassDnd()) ||
                (channel.canShowBadge() && !base.canShowBadge())) return baseId
            return id
        }

        fun channelForCategory(categoryId: Int): String = when (categoryId) {
            AncsConstants.CATEGORY_INCOMING_CALL -> CHANNEL_INCOMING_CALL
            AncsConstants.CATEGORY_MISSED_CALL -> CHANNEL_MESSAGES
            AncsConstants.CATEGORY_VOICEMAIL -> CHANNEL_MESSAGES
            AncsConstants.CATEGORY_SOCIAL -> CHANNEL_SOCIAL
            AncsConstants.CATEGORY_SCHEDULE -> CHANNEL_SCHEDULE
            AncsConstants.CATEGORY_EMAIL -> CHANNEL_EMAIL
            AncsConstants.CATEGORY_NEWS -> CHANNEL_OTHER
            AncsConstants.CATEGORY_HEALTH_FITNESS -> CHANNEL_OTHER
            AncsConstants.CATEGORY_BUSINESS_FINANCE -> CHANNEL_OTHER
            AncsConstants.CATEGORY_LOCATION -> CHANNEL_OTHER
            AncsConstants.CATEGORY_ENTERTAINMENT -> CHANNEL_OTHER
            else -> CHANNEL_OTHER
        }
    }
}
