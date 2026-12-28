package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import android.content.Context
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders
import androidx.wear.protolayout.DimensionBuilders
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import androidx.wear.tiles.Material3TileService
import androidx.wear.protolayout.material3.MaterialScope
import androidx.wear.protolayout.material3.primaryLayout
import androidx.wear.protolayout.material3.text
import androidx.wear.protolayout.material3.textEdgeButton
import androidx.wear.protolayout.types.layoutString
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.wearos.ancsbridge.ancs.AncsService
import com.wearos.ancsbridge.model.ConnectionState
import com.wearos.ancsbridge.ui.MainActivity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Shared helpers for the tools tiles and complications.
 * Taps only launch MainActivity with the EXTRA_PAGE value; no services are started here.
 */
object ToolsPages {
    const val EXTRA_PAGE = "wearbridge_page"
    const val PAGE_CAMERA = "camera"
    const val PAGE_FIND = "find"
    const val PAGE_STATUS = "status"
    const val PAGE_WEATHER = "weather"
    const val PAGE_GUIDE = "guide_route"

    /** Local watch battery from the sticky ACTION_BATTERY_CHANGED broadcast; null when unknown. */
    fun batteryPercent(context: Context): Int? {
        val intent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return null
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (scale <= 0 || level !in 0..scale) return null
        return (level.toLong() * 100 / scale).toInt()
    }

    /** Full link label for the status tile. */
    fun linkLabel(state: ConnectionState): String = when (state) {
        is ConnectionState.Connected -> say(R.string.link_linked)
        is ConnectionState.Connecting, is ConnectionState.Bonding, is ConnectionState.Scanning -> say(R.string.link_linking)
        is ConnectionState.Disconnected, is ConnectionState.Error -> say(R.string.link_off)
        is ConnectionState.Idle -> say(R.string.link_idle)
    }

    /** Current shared link state, read without starting AncsService. */
    fun currentLink(): ConnectionState = AncsService.sharedConnectionState.value

    /** Event-driven refresh only. A launcher without Tile or complication
     * support must not interrupt ANCS or the health collector. */
    fun refreshStatus(context: Context, battery: Boolean) {
        runCatching { TileService.getUpdater(context).requestUpdate(DeviceStatusTileService::class.java) }
        val source = if (battery) BatteryComplicationService::class.java else ConnectionComplicationService::class.java
        runCatching {
            ComplicationDataSourceUpdateRequester.create(context, ComponentName(context, source)).requestUpdateAll()
        }
    }

    /** A new forecast came: the tile and the watch face show it. */
    fun refreshWeather(context: Context) {
        runCatching { TileService.getUpdater(context).requestUpdate(WeatherTileService::class.java) }
        runCatching {
            ComplicationDataSourceUpdateRequester.create(context, ComponentName(context, WeatherComplicationService::class.java)).requestUpdateAll()
        }
    }

    fun timestamp(nowMillis: Long): String =
        SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(nowMillis))
}

/** Base for single-action tiles that launch MainActivity on one page. */
abstract class ToolsPageTileService(
    private val page: String,
    private val title: String,
    private val subtitle: String,
) : Material3TileService() {

    /** Content rows shown inside the tappable tile. */
    protected open fun rows(): List<LayoutElementBuilders.LayoutElement> = listOf(
        tileText(title, 20f, bold = true),
        tileSpacer(4f),
        tileText(subtitle, 12f, argb = SUBTEXT_ARGB),
    )

    /** Freshness in milliseconds; null keeps the tile static. */
    protected open fun freshnessMillis(): Long? = null

    override suspend fun MaterialScope.tileResponse(requestParams: RequestBuilders.TileRequest): TileBuilders.Tile {
        val root = tileRoot(this@ToolsPageTileService, page, rows())
        val freshness = freshnessMillis()
        val timeline = if (freshness == null) singleEntry(root) else {
            // Wear OS can defer a refresh. Expire the numbers independently of
            // the refresh request and retain a working status shortcut.
            val now = System.currentTimeMillis()
            val fallback = tileRoot(this@ToolsPageTileService, page, listOf(
                tileText(say(R.string.tile_outdated), 16f, bold = true), tileSpacer(6f), tileText(say(R.string.tile_check), 13f)
            ))
            TimelineBuilders.Timeline.Builder()
                .addTimelineEntry(TimelineBuilders.TimelineEntry.Builder()
                    .setValidity(TimelineBuilders.TimeInterval.Builder()
                        .setStartMillis(now).setEndMillis(now + 2 * freshness).build())
                    .setLayout(LayoutElementBuilders.Layout.Builder().setRoot(root).build()).build())
                .addTimelineEntry(TimelineBuilders.TimelineEntry.Builder()
                    .setLayout(LayoutElementBuilders.Layout.Builder().setRoot(fallback).build()).build())
                .build()
        }
        val builder = TileBuilders.Tile.Builder()
            .setResourcesVersion(RESOURCES_VERSION)
            .setTileTimeline(timeline)
        freshness?.let { builder.setFreshnessIntervalMillis(it) }
        return builder.build()
    }

    companion object {
        internal const val RESOURCES_VERSION = "4"
        internal const val BACKGROUND_ARGB = 0xFF1E6E5C.toInt()
        internal const val TEXT_ARGB = 0xFFFFFFFF.toInt()
        internal const val SUBTEXT_ARGB = 0xCCFFFFFF.toInt()
    }
}

/** Opens the camera capture page in MainActivity. */
class CameraTileService : ToolsPageTileService(
    page = ToolsPages.PAGE_CAMERA,
    title = say(R.string.home_camera),
    subtitle = say(R.string.tile_shutter),
)

/** Opens the find-phone page in MainActivity. */
class FindPhoneTileService : ToolsPageTileService(
    page = ToolsPages.PAGE_FIND,
    title = say(R.string.tile_find),
    subtitle = say(R.string.tile_ring),
)

/** Shows local watch battery and bridge link with the time it was checked. */
class DeviceStatusTileService : ToolsPageTileService(
    page = ToolsPages.PAGE_STATUS,
    title = say(R.string.tile_status),
    subtitle = say(R.string.tile_open),
) {
    override fun rows(): List<LayoutElementBuilders.LayoutElement> {
        val now = System.currentTimeMillis()
        val battery = ToolsPages.batteryPercent(this)
        val batteryText = battery?.let { say(R.string.tile_battery, it) } ?: say(R.string.tile_battery_unknown)
        val linkText = say(R.string.tile_link, ToolsPages.linkLabel(ToolsPages.currentLink()))
        return listOf(
            tileText(say(R.string.tile_status), 18f, bold = true),
            tileSpacer(4f),
            tileText(batteryText, 14f),
            tileText(linkText, 14f),
            tileSpacer(4f),
            tileText(say(R.string.tile_checked, ToolsPages.timestamp(now)), 11f, argb = SUBTEXT_ARGB),
        )
    }

    override fun freshnessMillis(): Long? = STATUS_FRESHNESS_MS

    companion object {
        /** Matches the 5 minute refresh interval for status values. */
        private const val STATUS_FRESHNESS_MS = 5 * 60_000L
    }
}

/** The sky now, one swipe away from the watch face. */
class WeatherTileService : ToolsPageTileService(
    page = ToolsPages.PAGE_WEATHER,
    title = say(R.string.home_weather),
    subtitle = say(R.string.tile_open),
) {
    override fun rows(): List<LayoutElementBuilders.LayoutElement> {
        android.os.Handler(android.os.Looper.getMainLooper()).post { WatchTools.askWeather() }
        val weather = WatchTools.weather?.takeUnless { it.isOld(System.currentTimeMillis()) } ?: return super.rows()
        return buildList {
            add(tileText(weather.place, 13f, argb = SUBTEXT_ARGB))
            add(tileText(weather.degrees(weather.celsius), 40f, bold = true))
            add(tileText(com.wearos.ancsbridge.Say.shown(WatchWeather.title(weather.code)), 16f))
            weather.days.firstOrNull()?.let { add(tileText("↑${weather.degrees(it.high)}  ↓${weather.degrees(it.low)}  ${it.rain}%", 14f)) }
            add(tileText("${weather.elevation} m", 12f, argb = SUBTEXT_ARGB))
        }
    }

    override fun freshnessMillis(): Long? = 30 * 60_000L
}

/** Legacy tile kept for users who already added it. Opens the Tools screen. */
class ToolsTileService : TileService() {

    override fun onTileRequest(
        requestParams: RequestBuilders.TileRequest
    ): ListenableFuture<TileBuilders.Tile> = Futures.immediateFuture(buildTile())

    override fun onTileResourcesRequest(
        requestParams: RequestBuilders.ResourcesRequest
    ): ListenableFuture<ResourceBuilders.Resources> = Futures.immediateFuture(
        ResourceBuilders.Resources.Builder().setVersion(LEGACY_RESOURCES_VERSION).build()
    )

    private fun buildTile(): TileBuilders.Tile {
        val activity = ActionBuilders.AndroidActivity.Builder()
            .setPackageName(packageName)
            .setClassName(MainActivity::class.java.name)
            .addKeyToExtraMapping(
                EXTRA_OPEN_TOOLS,
                ActionBuilders.AndroidBooleanExtra.Builder().setValue(true).build()
            )
            .build()
        val clickable = ModifiersBuilders.Clickable.Builder()
            .setId("camera_find_phone")
            .setOnClick(ActionBuilders.LaunchAction.Builder().setAndroidActivity(activity).build())
            .build()
        val modifiers = ModifiersBuilders.Modifiers.Builder()
            .setClickable(clickable)
            .setBackground(
                ModifiersBuilders.Background.Builder()
                    .setColor(ColorBuilders.argb(ToolsPageTileService.BACKGROUND_ARGB))
                    .setCorner(
                        ModifiersBuilders.Corner.Builder()
                            .setRadius(DimensionBuilders.dp(28f))
                            .build()
                    )
                    .build()
            )
            .setPadding(
                ModifiersBuilders.Padding.Builder().setAll(DimensionBuilders.dp(12f)).build()
            )
            .build()
        val column = LayoutElementBuilders.Column.Builder()
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(tileText(LEGACY_TILE_LABEL, 20f, bold = true))
            .addContent(tileSpacer(4f))
            .addContent(tileText(say(R.string.tile_open), 12f, argb = ToolsPageTileService.SUBTEXT_ARGB))
            .build()
        val root = LayoutElementBuilders.Box.Builder()
            .setWidth(DimensionBuilders.expand())
            .setHeight(DimensionBuilders.expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(modifiers)
            .addContent(column)
            .build()
        return TileBuilders.Tile.Builder()
            .setResourcesVersion(LEGACY_RESOURCES_VERSION)
            .setTileTimeline(singleEntry(root))
            .build()
    }

    companion object {
        const val EXTRA_OPEN_TOOLS = "open_tools"
        private const val LEGACY_RESOURCES_VERSION = "2"
        private const val LEGACY_TILE_LABEL = "Camera & Find Phone"
    }
}

private fun tileText(
    value: String,
    sp: Float,
    bold: Boolean = false,
    argb: Int = ToolsPageTileService.TEXT_ARGB,
): LayoutElementBuilders.LayoutElement = LayoutElementBuilders.Text.Builder()
    .setText(value)
    .setMaxLines(2)
    .setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
    .setFontStyle(
        LayoutElementBuilders.FontStyle.Builder()
            .setSize(DimensionBuilders.sp(sp))
            .setWeight(
                if (bold) LayoutElementBuilders.FONT_WEIGHT_BOLD
                else LayoutElementBuilders.FONT_WEIGHT_NORMAL
            )
            .setColor(ColorBuilders.argb(argb))
            .build()
    )
    .build()

private fun tileSpacer(dp: Float): LayoutElementBuilders.LayoutElement =
    LayoutElementBuilders.Spacer.Builder().setHeight(DimensionBuilders.dp(dp)).build()

private fun MaterialScope.tileRoot(
    context: Context,
    page: String,
    rows: List<LayoutElementBuilders.LayoutElement>,
): LayoutElementBuilders.LayoutElement {
    val activity = ActionBuilders.AndroidActivity.Builder()
        .setPackageName(context.packageName)
        .setClassName(MainActivity::class.java.name)
        .addKeyToExtraMapping(
            ToolsPages.EXTRA_PAGE,
            ActionBuilders.AndroidStringExtra.Builder().setValue(page).build()
        )
        .build()
    val clickable = ModifiersBuilders.Clickable.Builder()
        .setId("tools_$page")
        .setOnClick(ActionBuilders.LaunchAction.Builder().setAndroidActivity(activity).build())
        .build()
    val column = LayoutElementBuilders.Column.Builder()
        .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
    rows.forEach { column.addContent(it) }
    return primaryLayout(
        mainSlot = { column.build() },
        bottomSlot = { textEdgeButton(onClick = clickable) { text(say(R.string.tile_open_button).layoutString) } },
        onClick = clickable
    )
}

private fun singleEntry(root: LayoutElementBuilders.LayoutElement): TimelineBuilders.Timeline =
    TimelineBuilders.Timeline.Builder()
        .addTimelineEntry(
            TimelineBuilders.TimelineEntry.Builder()
                .setLayout(LayoutElementBuilders.Layout.Builder().setRoot(root).build())
                .build()
        )
        .build()
