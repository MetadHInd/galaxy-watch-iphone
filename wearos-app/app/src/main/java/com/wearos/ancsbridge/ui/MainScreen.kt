package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.material.icons.automirrored.rounded.Message
import androidx.compose.material.icons.rounded.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.ui.NavDisplay
import androidx.wear.compose.foundation.lazy.*
import androidx.wear.compose.material3.*
import androidx.wear.compose.navigation3.rememberSwipeDismissableSceneStrategy
import com.wearos.ancsbridge.ancs.NotificationSettingsScreen
import com.wearos.ancsbridge.health.TodayStats
import com.wearos.ancsbridge.model.ConnectionState
import com.wearos.ancsbridge.tools.ToolsScreen
import com.wearos.ancsbridge.tools.ToolsPages
import com.wearos.ancsbridge.tools.WatchTools
import com.wearos.ancsbridge.viewmodel.MainViewModel

@Composable
private fun Menu(title: String, action: String? = null, run: () -> Unit = {},
                 content: TransformingLazyColumnScope.() -> Unit) {
    val state = rememberTransformingLazyColumnState()
    val list: @Composable BoxScope.(PaddingValues) -> Unit = { padding ->
        TransformingLazyColumn(state = state, contentPadding = padding,
            modifier = Modifier.fillMaxSize().padding(horizontal = 10.dp)) {
            item { Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Title(title) } }
            content()
        }
    }
    if (action == null) ScreenScaffold(scrollState = state, content = list)
    else ScreenScaffold(scrollState = state, edgeButton = {
        EdgeButton(onClick = run) { Text(action) }
    }, content = list)
}

@Composable
fun StartupPermissionScreen(openSettings: () -> Unit) {
    AppScaffold {
        Menu("WearBridge", say(R.string.menu_settings), openSettings) {
            item { Hint(say(R.string.menu_permissions)) }
        }
    }
}

@Composable
fun MainScreen(viewModel: MainViewModel, onPairWithoutApp: () -> Unit, initialPage: String = "home",
               onRequestHealth: () -> Unit, onBattery: () -> Unit) {
    var page by rememberSaveable { mutableStateOf(initialPage) }
    var fromSettings by rememberSaveable { mutableStateOf(false) }
    val back = {
        page = if (fromSettings && page != "settings") "settings" else "home"
        if (page == "home") fromSettings = false
    }
    // Opening the app during a trip goes straight to the route
    LifecycleStartEffect(Unit) {
        if (page == "home" && WatchTools.guide?.arrived == false) page = ToolsPages.PAGE_GUIDE
        onStopOrDispose {}
    }
    AppScaffold {
        NavDisplay(
            backStack = when {
                page == "home" -> listOf("home")
                fromSettings && page != "settings" -> listOf("home", "settings", page)
                else -> listOf("home", page)
            },
            onBack = back,
            sceneStrategies = listOf(rememberSwipeDismissableSceneStrategy<String>()),
            entryProvider = entryProvider<String> {
                entry("home") { Home(viewModel, onRequestHealth) { page = it } }
                entry("today") { Today(viewModel) }
                entry("guide") { Guide() }
                entry("settings") { Settings(viewModel) { fromSettings = true; page = it } }
                entry("pair") { Pair(viewModel, onPairWithoutApp, back) }
                for (tool in listOf("camera", "find", "tools")) {
                    entry(tool) { ToolsScreen(tool, back) }
                }
                entry("alerts") { LocalActions { NotificationSettingsScreen(back) } }
                entry("replies") { CallReplySettings(back) }
                entry("contacts") { ContactsScreen() }
                entry("chat") { ChatScreen(back) }
                entry("shared") { SharedScreen() }
                entry("guide_route") { GuideScreen(back) }
                entry("weather") { WeatherScreen() }
                entry("agenda") { AgendaScreen() }
                entry("battery") {
                    Menu(say(R.string.menu_background), say(R.string.menu_review), onBattery) {
                        item { Hint(say(R.string.menu_background_hint)) }
                    }
                }
                entry("status") { DeviceStatusScreen(viewModel, back) }
                entry("health") {
                    Menu(say(R.string.menu_health), say(R.string.menu_review), onRequestHealth) {
                        item { Hint(say(R.string.menu_health_hint)) }
                        item { Hint(say(R.string.menu_health_connect_hint)) }
                    }
                }
                entry("clear") {
                    Menu(say(R.string.menu_clear_ask)) {
                        item { Hint(say(R.string.menu_clear_hint)) }
                        item { WideButton(say(R.string.menu_clear), Ink.FillRed) { viewModel.clearAllNotifications(); back() } }
                        item { WideButton(say(R.string.cancel), run = back) }
                    }
                }
                entry("disconnect") {
                    Menu(say(R.string.menu_disconnect_ask)) {
                        item { Hint(say(R.string.menu_disconnect_hint)) }
                        item { WideButton(say(R.string.menu_disconnect), Ink.FillRed) { viewModel.disconnect(); back() } }
                        item { WideButton(say(R.string.cancel), run = back) }
                    }
                }
            }
        )
    }
}

/** One card per thing the watch can do, with a line that says what it is for. */
private fun TransformingLazyColumnScope.action(name: String, detail: String, image: ImageVector, color: Color, run: () -> Unit) {
    item { OpenCard(name, detail, image, color, run) }
}

@Composable
private fun Home(model: MainViewModel, requestHealth: () -> Unit, open: (String) -> Unit) {
    val state by model.connectionState.collectAsStateWithLifecycle()
    val today by TodayStats.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val online = state is ConnectionState.Connected
    val busy = state is ConnectionState.Bonding || state is ConnectionState.Connecting
    val paired = !online && !busy && model.hasBondedIPhone()
    // Read again on every return to the app: access may have changed in the system settings
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsStateWithLifecycle()
    val sensorsReady = remember(lifecycle) { hasHealthAccess(context) }
    val music = remember { musicScreen(context) }
    val maps = remember { context.packageManager.getLaunchIntentForPackage("com.google.android.apps.maps") }
    val center = hub(online, busy, paired, sensorsReady, route = WatchTools.guide != null)
    val weather = WatchTools.weather?.takeUnless { it.isOld(System.currentTimeMillis()) }
    RingHome(homeActions(music != null, maps != null),
        HomeNow(center, today.on(java.time.LocalDate.now().toEpochDay()).steps ?: 0, weather?.let { it.degrees(it.celsius) }, WatchTools.guide),
        onHub = {
            when (center) {
                Hub.ROUTE -> open("guide_route")
                Hub.PAIR -> open("pair")
                Hub.CONNECT -> model.startService()
                Hub.HEALTH -> requestHealth()
                Hub.WAIT, Hub.STEPS -> open("today")
            }
        }) { action ->
        when (action) {
            HomeAction.CALL -> open("contacts")
            HomeAction.MUSIC -> music?.let { runCatching { context.startActivity(it) } }
            HomeAction.MAPS -> if (WatchTools.guide != null) open("guide_route") else maps?.let { runCatching { context.startActivity(it) } }
            HomeAction.FIND -> open("find")
            HomeAction.WEATHER -> open("weather")
            HomeAction.CALENDAR -> open("agenda")
            HomeAction.CAMERA -> open("camera")
            HomeAction.ALERTS -> open("alerts")
            HomeAction.REPLIES -> open("replies")
            HomeAction.MORE -> open("settings")
        }
    }
}

/** The day at a glance, one figure per line, and the connection. */
@Composable
private fun Today(model: MainViewModel) {
    val state by model.connectionState.collectAsStateWithLifecycle()
    val blocked by model.healthMtuBlocked.collectAsStateWithLifecycle()
    val stats by TodayStats.state.collectAsStateWithLifecycle()
    val altitude = rememberAltitude(WatchTools.weather)
    Menu(say(R.string.today)) {
        for (figure in todayFigures(stats)) item { FigureCard(figure.name, figure.value, null, figure.image, figure.color) }
        altitude?.let { metres -> item { FigureCard(say(R.string.altitude), say(R.string.metres, metres), null, Icons.Rounded.Terrain, Color(0xFFA7D88F)) } }
        if (blocked) item { Hint(say(R.string.today_blocked)) }
        item {
            val current = state
            Hint(when (current) {
                is ConnectionState.Connected -> say(R.string.today_connected, current.deviceName ?: "iPhone")
                is ConnectionState.Bonding -> say(R.string.today_confirm)
                is ConnectionState.Connecting -> say(R.string.connecting)
                else -> say(R.string.today_away)
            })
        }
    }
}

internal class Figure(val value: String, val name: String, val image: ImageVector, val color: Color)

internal fun todayFigures(stats: TodayStats, day: Long = java.time.LocalDate.now().toEpochDay()): List<Figure> {
    val now = stats.on(day)
    fun text(format: String, vararg values: Any) = format.format(java.util.Locale.US, *values)
    return listOf(
        Figure(text("%,d", now.steps ?: 0), say(R.string.today_steps), Icons.AutoMirrored.Rounded.DirectionsWalk, Color(0xFF22C55E)),
        Figure(now.distanceM?.let { text("%.2f km", it / 1000) } ?: say(R.string.today_walk), say(R.string.today_distance), Icons.Rounded.Route, Color(0xFF60A5FA)),
        Figure(now.bpm?.let { say(R.string.today_bpm, it) } ?: say(R.string.today_wear), say(R.string.today_heart), Icons.Rounded.Favorite, Color(0xFFF87171)),
        Figure(now.sleepMinutes?.let { "${it / 60} h ${it % 60} min" } ?: say(R.string.today_wear_tonight), say(R.string.today_sleep), Icons.Rounded.Bedtime, Color(0xFFA78BFA))
    )
}

private fun hasHealthAccess(context: Context): Boolean = listOf(
    Manifest.permission.ACTIVITY_RECOGNITION, Manifest.permission.BODY_SENSORS, Manifest.permission.BODY_SENSORS_BACKGROUND
).all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

/** The system's own player, which shows the iPhone's song. Null on watches without it. */
private fun musicScreen(context: Context): Intent? = listOf(
    "com.samsung.android.wearable.media.sessions", "com.google.android.wearable.media.sessions"
).map {
    Intent().setClassName(it, "com.google.android.clockwork.media.umo.UmoActivity").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}.firstOrNull { it.resolveActivityInfo(context.packageManager, 0)?.exported == true }

@Composable
private fun Guide() {
    Menu(say(R.string.guide_title)) {
        for ((name, detail) in listOf(
            say(R.string.guide_read) to say(R.string.guide_read_text),
            say(R.string.guide_reply) to say(R.string.guide_reply_text),
            say(R.string.guide_answer) to say(R.string.guide_answer_text),
            say(R.string.guide_call) to say(R.string.guide_call_text),
            say(R.string.home_weather) to say(R.string.guide_weather_text),
            say(R.string.home_calendar) to say(R.string.guide_calendar_text),
            say(R.string.home_music) to say(R.string.guide_music_text),
            say(R.string.home_maps) to say(R.string.guide_maps_text),
            say(R.string.guide_health) to say(R.string.guide_health_text),
            say(R.string.today_sleep) to say(R.string.guide_sleep_text)
        )) item {
            Column(Modifier.fillMaxWidth().card(Ink.FillBlue).padding(horizontal = 14.dp, vertical = 10.dp)) {
                Text(name, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(detail, color = Ink.Quiet, fontSize = 14.sp, lineHeight = 17.sp)
            }
        }
    }
}

@Composable
private fun Settings(model: MainViewModel, open: (String) -> Unit) {
    val state by model.connectionState.collectAsStateWithLifecycle()
    Menu(say(R.string.home_more)) {
        action(say(R.string.guide_title), say(R.string.more_guide_text), Icons.Rounded.Lightbulb, Color(0xFFB45309)) { open("guide") }
        action(say(R.string.home_alerts), say(R.string.more_alerts_text), Icons.Rounded.Notifications, Color(0xFFC2410C)) { open("alerts") }
        action(say(R.string.more_replies), say(R.string.more_replies_text), Icons.AutoMirrored.Rounded.Message, Color(0xFF15803D)) { open("replies") }
        action(say(R.string.menu_clear), say(R.string.more_clear_text), Icons.Rounded.ClearAll, Color(0xFF52525B)) { open("clear") }
        action(say(R.string.more_status), say(R.string.more_status_text), Icons.Rounded.PhoneIphone, Color(0xFF1D4ED8)) { open("status") }
        action(say(R.string.more_tools), say(R.string.more_tools_text), Icons.Rounded.Build, Color(0xFF52525B)) { open("tools") }
        action(say(R.string.menu_health), say(R.string.more_health_text), Icons.Rounded.Favorite, Color(0xFFBE185D)) { open("health") }
        action(say(R.string.more_background), say(R.string.more_background_text), Icons.Rounded.BatteryFull, Color(0xFF0F766E)) { open("battery") }
        action(say(R.string.more_pair), say(R.string.more_pair_text), Icons.Rounded.Add, Color(0xFF0A60D0)) { open("pair") }
        if (state is ConnectionState.Connected) {
            action(say(R.string.menu_disconnect), say(R.string.more_disconnect_text), Icons.Rounded.LinkOff, Color(0xFFD70015)) { open("disconnect") }
        }
    }
}

@Composable
private fun Pair(model: MainViewModel, withoutApp: () -> Unit, back: () -> Unit) {
    val state by model.connectionState.collectAsStateWithLifecycle()
    val scanning by model.isScanning.collectAsStateWithLifecycle()
    val status by model.scanStatus.collectAsStateWithLifecycle()
    LaunchedEffect(state) { if (state is ConnectionState.Connected) back() }
    DisposableEffect(model) { onDispose { model.stopScan() } }
    Menu(say(R.string.home_pair)) {
        when (state) {
            is ConnectionState.Connecting -> item { Hint(say(R.string.connecting)) }
            is ConnectionState.Bonding -> item { Hint(say(R.string.pair_accept_short)) }
            else -> {
                item { Hint(say(R.string.pair_open_add)) }
                if (status.isNotBlank()) item { Hint(status) }
                item {
                    WideButton(if (scanning) say(R.string.pair_stop) else say(R.string.pair_start), if (scanning) Ink.Key else Ink.FillBlue) {
                        if (scanning) model.stopScan() else model.scanAndConnect()
                    }
                }
                if (!scanning) item { WideButton(say(R.string.pair_without_app), run = withoutApp) }
            }
        }
    }
}
