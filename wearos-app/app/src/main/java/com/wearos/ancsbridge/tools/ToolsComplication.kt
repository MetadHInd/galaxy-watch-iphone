package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.NoDataComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeRange
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import com.wearos.ancsbridge.ui.MainActivity
import java.time.Instant

/** Short text content. [text] must be at most 7 characters. Tap always opens [page]. */
data class ShortSpec(
    val text: String,
    val description: String,
    val page: String,
    val requestCode: Int,
    /** Validity window from now; null means no validity range is set. */
    val validMs: Long? = null,
)

/** Shared short-text builder: one immutable PendingIntent per complication, unique request code. */
fun Context.buildShortTextData(spec: ShortSpec): ComplicationData {
    require(spec.text.length <= MAX_SHORT_TEXT) { "Complication text too long" }
    val intent = Intent(this, MainActivity::class.java)
        .putExtra(ToolsPages.EXTRA_PAGE, spec.page)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    val tap = PendingIntent.getActivity(
        this, spec.requestCode, intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val text: ComplicationText = PlainComplicationText.Builder(spec.text).build()
    val description: ComplicationText = PlainComplicationText.Builder(spec.description).build()
    val builder = ShortTextComplicationData.Builder(text, description).setTapAction(tap)
    spec.validMs?.let { validMs ->
        val now = System.currentTimeMillis()
        builder.setValidTimeRange(
            TimeRange.between(Instant.ofEpochMilli(now), Instant.ofEpochMilli(now + validMs))
        )
    }
    return builder.build()
}

/** Base for short-text-only complication services. Public so manifest entries resolve. */
abstract class ShortTextToolsComplicationService : ComplicationDataSourceService() {

    /** Live content for the current state. */
    protected abstract fun liveSpec(): ShortSpec

    /** Synthetic content for the watch face picker. */
    protected abstract fun previewSpec(): ShortSpec

    override fun onComplicationRequest(
        request: ComplicationRequest,
        listener: ComplicationDataSourceService.ComplicationRequestListener
    ) {
        val data = if (request.complicationType == ComplicationType.SHORT_TEXT) {
            buildShortTextData(liveSpec())
        } else {
            NoDataComplicationData()
        }
        listener.onComplicationData(data)
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? =
        if (type == ComplicationType.SHORT_TEXT) buildShortTextData(previewSpec()) else null
}

/** Camera shortcut. */
class CameraComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec() = ShortSpec(
        text = say(R.string.home_camera),
        description = say(R.string.face_camera),
        page = ToolsPages.PAGE_CAMERA,
        requestCode = REQUEST_CAMERA,
    )

    override fun previewSpec() = liveSpec()
}

/** Find-phone shortcut. */
class FindPhoneComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec() = ShortSpec(
        text = say(R.string.home_find),
        description = say(R.string.face_find),
        page = ToolsPages.PAGE_FIND,
        requestCode = REQUEST_FIND,
    )

    override fun previewSpec() = liveSpec()
}

/** Local watch battery percentage; unknown shows a placeholder. Validity 10 minutes. */
class BatteryComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec(): ShortSpec {
        val percent = ToolsPages.batteryPercent(this)
        return ShortSpec(
            text = percent?.let { "$it%" } ?: "--%",
            description = percent?.let { say(R.string.face_battery, it) } ?: say(R.string.tile_battery_unknown),
            page = ToolsPages.PAGE_STATUS,
            requestCode = REQUEST_BATTERY,
            validMs = VALID_MS,
        )
    }

    // Synthetic value for the picker only; not a real reading.
    override fun previewSpec() = ShortSpec(
        text = "86%",
        description = say(R.string.face_battery_preview),
        page = ToolsPages.PAGE_STATUS,
        requestCode = REQUEST_BATTERY,
    )
}

/** Temperature outside, from the iPhone's forecast. */
class WeatherComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec(): ShortSpec {
        android.os.Handler(android.os.Looper.getMainLooper()).post { WatchTools.askWeather() }
        val weather = WatchTools.weather?.takeUnless { it.isOld(System.currentTimeMillis()) }
        val degrees = weather?.let { it.degrees(it.celsius) }
        return ShortSpec(
            text = degrees ?: "--°",
            description = weather?.let { "$degrees, ${com.wearos.ancsbridge.Say.shown(WatchWeather.title(it.code))}" } ?: say(R.string.face_weather_unknown),
            page = ToolsPages.PAGE_WEATHER,
            requestCode = REQUEST_WEATHER,
            validMs = 3 * 3_600_000L,
        )
    }

    // Synthetic value for the picker only
    override fun previewSpec() = ShortSpec("21°", say(R.string.face_weather_preview), ToolsPages.PAGE_WEATHER, REQUEST_WEATHER)
}

/** Bridge link state from the shared connection flow. Validity 10 minutes. */
class ConnectionComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec(): ShortSpec {
        val label = ToolsPages.linkLabel(ToolsPages.currentLink())
        return ShortSpec(
            text = label,
            description = say(R.string.face_link, label),
            page = ToolsPages.PAGE_STATUS,
            requestCode = REQUEST_CONNECTION,
            validMs = VALID_MS,
        )
    }

    override fun previewSpec() = ShortSpec(
        text = say(R.string.link_linked),
        description = say(R.string.face_link_preview),
        page = ToolsPages.PAGE_STATUS,
        requestCode = REQUEST_CONNECTION,
    )
}

/** Opens the watch status page, where sync state is shown. */
class SyncComplicationService : ShortTextToolsComplicationService() {
    override fun liveSpec() = ShortSpec(
        text = say(R.string.face_sync),
        description = say(R.string.face_sync_text),
        page = ToolsPages.PAGE_STATUS,
        requestCode = REQUEST_SYNC,
    )

    override fun previewSpec() = liveSpec()
}

/** Legacy complication kept for users who already added it. Opens the Tools screen. */
class ToolsComplicationService : ComplicationDataSourceService() {

    override fun onComplicationRequest(
        request: ComplicationRequest,
        listener: ComplicationDataSourceService.ComplicationRequestListener
    ) {
        val data = if (request.complicationType == ComplicationType.SHORT_TEXT) {
            buildData()
        } else {
            NoDataComplicationData()
        }
        listener.onComplicationData(data)
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? =
        if (type == ComplicationType.SHORT_TEXT) buildData() else null

    private fun buildData(): ComplicationData {
        val intent = Intent(this, MainActivity::class.java)
            .putExtra(ToolsTileService.EXTRA_OPEN_TOOLS, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(
            this, REQUEST_LEGACY, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val text: ComplicationText = PlainComplicationText.Builder(LEGACY_LABEL).build()
        return ShortTextComplicationData.Builder(text, text)
            .setTapAction(tap)
            .build()
    }

    companion object {
        private const val LEGACY_LABEL = "Tools"
        private const val REQUEST_LEGACY = 0x7001
    }
}

private const val MAX_SHORT_TEXT = 7
private const val VALID_MS = 10 * 60_000L
private const val REQUEST_CAMERA = 0x7101
private const val REQUEST_FIND = 0x7102
private const val REQUEST_BATTERY = 0x7103
private const val REQUEST_CONNECTION = 0x7104
private const val REQUEST_SYNC = 0x7105
private const val REQUEST_WEATHER = 0x7106
