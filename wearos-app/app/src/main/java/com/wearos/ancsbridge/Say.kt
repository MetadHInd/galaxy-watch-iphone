package com.wearos.ancsbridge

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import androidx.annotation.StringRes
import java.util.Locale

/** The words of the app in the language of the watch, from anywhere: screens, tiles, notifications and services. */
@SuppressLint("StaticFieldLeak")
internal object Say {
    /** The application, which lives as long as the process. */
    var app: Context? = null

    /** Where the words come from. The unit tests, without Android, read the same file. */
    var read: (Int, Array<out Any>) -> String = { id, with -> app?.getString(id, *with).orEmpty() }

    private var spoken: Locale? = null
    private var words = emptyMap<String, String>()

    /** For what the logic names in English, such as the weather: the same thing in the language of the watch. */
    fun shown(english: String): String {
        val context = app ?: return english
        val now = context.resources.configuration.locales[0]
        if (now.language == "en") return english
        if (spoken != now) {
            val source = context.createConfigurationContext(Configuration(context.resources.configuration).apply { setLocale(Locale.ENGLISH) })
            words = NAMED.associate { source.getString(it) to context.getString(it) }
            spoken = now
        }
        return words[english] ?: english
    }

    private val NAMED: List<Int> = listOf(
        R.string.air_good, R.string.air_hazardous, R.string.air_moderate, R.string.air_sensitive,
        R.string.air_unhealthy, R.string.air_very_unhealthy, R.string.camera_stop_video, R.string.cancel,
        R.string.command_capture, R.string.command_flip, R.string.find_ring, R.string.moon_first_quarter, R.string.moon_full, R.string.moon_last_quarter,
        R.string.moon_new, R.string.moon_waning_crescent, R.string.moon_waning_gibbous, R.string.moon_waxing_crescent,
        R.string.moon_waxing_gibbous, R.string.sky_clear, R.string.sky_cloudy, R.string.sky_drizzle,
        R.string.sky_fog, R.string.sky_mostly_clear, R.string.sky_partly_cloudy, R.string.sky_rain,
        R.string.sky_showers, R.string.sky_snow, R.string.sky_storm, R.string.trend_falling,
        R.string.trend_rising, R.string.trend_steady, R.string.uv_extreme, R.string.uv_high,
        R.string.uv_low, R.string.uv_moderate, R.string.uv_very_high, R.string.wind_sw,
        R.string.wind_w, R.string.wind_nw
    )
}

internal fun say(@StringRes id: Int, vararg with: Any): String = Say.read(id, with)
