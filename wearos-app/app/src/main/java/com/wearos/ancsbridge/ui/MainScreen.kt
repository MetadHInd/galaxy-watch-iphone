package com.wearos.ancsbridge.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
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
            item { ListHeader { Text(title) } }
            content()
        }
    }
    if (action == null) ScreenScaffold(scrollState = state, content = list)
    else ScreenScaffold(scrollState = state, edgeButton = {
        EdgeButton(onClick = run) { Text(action) }
    }, content = list)
}

@Composable
private fun Note(text: String) {
    Text(text, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp))
}

@Composable
fun StartupPermissionScreen(openSettings: () -> Unit) {
    AppScaffold {
        Menu("WearBridge", "App settings", openSettings) {
            item { Note("Allow Nearby devices and Notifications to connect to your iPhone.") }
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
                entry("guide_route") { GuideScreen(back) }
                entry("weather") { WeatherScreen() }
                entry("agenda") { AgendaScreen() }
                entry("battery") {
                    Menu("Background access", "Review", onBattery) {
                        item { Note("If alerts stop when the screen is off, allow WearBridge to run in the background. This may increase battery use.") }
                    }
                }
                entry("status") { DeviceStatusScreen(viewModel, back) }
                entry("health") {
                    Menu("Health access", "Review", onRequestHealth) {
                        item { Note("Motion measures activity. Heart rate needs sensor access, including in the background.") }
                        item { Note("Health Connect can share sleep and workouts when available. Skip any optional permission.") }
                    }
                }
                entry("clear") {
                    Menu("Clear alerts?") {
                        item { Note("Remove alerts on this watch only.") }
                        item { Button(onClick = { viewModel.clearAllNotifications(); back() }) { Text("Clear alerts") } }
                        item { FilledTonalButton(onClick = back) { Text("Cancel") } }
                    }
                }
                entry("disconnect") {
                    Menu("Disconnect?") {
                        item { Note("Notifications and sync will pause until you reconnect.") }
                        item { Button(onClick = { viewModel.disconnect(); back() }) { Text("Disconnect") } }
                        item { FilledTonalButton(onClick = back) { Text("Cancel") } }
                    }
                }
            }
        )
    }
}

/** One big button per thing the watch can do, with a line that says what it is for. */
private fun TransformingLazyColumnScope.action(name: String, detail: String, image: ImageVector, run: () -> Unit) {
    item {
        FilledTonalButton(onClick = run, modifier = Modifier.fillMaxWidth(),
            secondaryLabel = { Text(detail, maxLines = 2) },
            icon = { Icon(image, contentDescription = null) }) { Text(name) }
    }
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
    Menu("Today") {
        for (figure in todayFigures(stats)) item {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(figure.image, contentDescription = null, tint = figure.color, modifier = Modifier.size(28.dp))
                Column {
                    Text(figure.value, style = MaterialTheme.typography.titleLarge)
                    Text(figure.name, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        altitude?.let { metres ->
            item {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Terrain, contentDescription = null, tint = Color(0xFFA7D88F), modifier = Modifier.size(28.dp))
                    Column {
                        Text("$metres m", style = MaterialTheme.typography.titleLarge)
                        Text("altitude", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        if (blocked) item { Note("Some records are waiting for a larger Bluetooth packet. Reconnect to retry.") }
        item {
            val current = state
            Note(when (current) {
                is ConnectionState.Connected -> "Connected to ${current.deviceName ?: "iPhone"}"
                is ConnectionState.Bonding -> "Confirm pairing on iPhone"
                is ConnectionState.Connecting -> "Connecting…"
                else -> "iPhone is not nearby"
            })
        }
    }
}

internal class Figure(val value: String, val name: String, val image: ImageVector, val color: Color)

internal fun todayFigures(stats: TodayStats, day: Long = java.time.LocalDate.now().toEpochDay()): List<Figure> {
    val now = stats.on(day)
    fun text(format: String, vararg values: Any) = format.format(java.util.Locale.US, *values)
    return listOf(
        Figure(text("%,d", now.steps ?: 0), "steps", Icons.AutoMirrored.Rounded.DirectionsWalk, Color(0xFF22C55E)),
        Figure(now.distanceM?.let { text("%.2f km", it / 1000) } ?: "Walk to start", "distance", Icons.Rounded.Route, Color(0xFF60A5FA)),
        Figure(now.bpm?.let { "$it bpm" } ?: "Wear the watch", "heart rate", Icons.Rounded.Favorite, Color(0xFFF87171)),
        Figure(now.sleepMinutes?.let { "${it / 60} h ${it % 60} min" } ?: "Wear it tonight", "sleep", Icons.Rounded.Bedtime, Color(0xFFA78BFA))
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
    Menu("What can I do?") {
        for ((name, detail) in listOf(
            "Read messages" to "Alerts from your iPhone appear here. Swipe down or up to see them again.",
            "Reply" to "Open a Messages or WhatsApp alert and tap Reply. Speak or type. Then tap the alert on your iPhone to send it.",
            "Answer calls" to "Tap the green button. You talk through the watch when its hands-free link is on. If not, the iPhone answers.",
            "Call someone" to "Open Call and choose a contact. Tap A–Z to jump to a letter.",
            "Weather" to "The forecast from your iPhone, and the altitude from the watch's own sensor.",
            "Calendar" to "Your next events and reminders. Turn it on in WearBridge on your iPhone.",
            "Music" to "Play something on your iPhone and control it from here.",
            "Maps" to "On your iPhone choose a place in Where to? and tap Go: the next turn appears here with the iPhone's location. Google Maps on the watch uses its own GPS, which is slow indoors.",
            "Health" to "Steps and heart rate go to Apple Health while the watch is near your iPhone.",
            "Sleep" to "Wear the watch to bed, charged. Your sleep reaches Apple Health after you wake up."
        )) item {
            Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(name, style = MaterialTheme.typography.titleMedium)
                Text(detail, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}

@Composable
private fun Settings(model: MainViewModel, open: (String) -> Unit) {
    val state by model.connectionState.collectAsStateWithLifecycle()
    Menu("More") {
        action("What can I do?", "Messages, calls and more", Icons.Rounded.Lightbulb) { open("guide") }
        action("Alerts", "Choose apps and vibration", Icons.Rounded.Notifications) { open("alerts") }
        action("Call replies", "Texts for calls you decline", Icons.AutoMirrored.Rounded.Message) { open("replies") }
        action("Clear alerts", "Only on this watch", Icons.Rounded.ClearAll) { open("clear") }
        action("Status", "Battery, sync and signal", Icons.Rounded.PhoneIphone) { open("status") }
        action("Tools", "Pairing code and access", Icons.Rounded.Build) { open("tools") }
        action("Health access", "Sensors and Health Connect", Icons.Rounded.Favorite) { open("health") }
        action("Background", "Keep alerts with the screen off", Icons.Rounded.BatteryFull) { open("battery") }
        action("Pair", "Add or change iPhone", Icons.Rounded.Add) { open("pair") }
        if (state is ConnectionState.Connected) {
            action("Disconnect", "Pause alerts and sync", Icons.Rounded.LinkOff) { open("disconnect") }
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
    Menu("Pair iPhone") {
        when (state) {
            is ConnectionState.Connecting -> item { Note("Connecting…") }
            is ConnectionState.Bonding -> item { Note("Accept the pairing request on your iPhone.") }
            else -> {
                item { Note("Open Add Watch in WearBridge on your iPhone.") }
                if (status.isNotBlank()) item { Note(status) }
                item {
                    Button(onClick = { if (scanning) model.stopScan() else model.scanAndConnect() }) {
                        Text(if (scanning) "Stop scanning" else "Start scanning")
                    }
                }
                if (!scanning) item { FilledTonalButton(onClick = withoutApp) { Text("Pair without app") } }
            }
        }
    }
}
