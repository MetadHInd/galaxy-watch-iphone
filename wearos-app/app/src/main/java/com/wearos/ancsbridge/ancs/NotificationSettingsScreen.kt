package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import androidx.wear.compose.material3.SwitchButton
import androidx.wear.compose.material3.TimePicker
import androidx.wear.compose.material3.RadioButton
import com.wearos.ancsbridge.ui.LocalActionRow
import java.time.LocalTime

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.wearos.ancsbridge.ui.PaintButton as Button
import com.wearos.ancsbridge.ui.Heading
import com.wearos.ancsbridge.ui.Hint
import com.wearos.ancsbridge.ui.Ink
import com.wearos.ancsbridge.ui.Title
import com.wearos.ancsbridge.ui.card
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyListScope
import androidx.wear.compose.material3.Text

/** Internal pages of the notification settings screen. Back is handled inside this file. */
private sealed class SettingsPage {
    object Main : SettingsPage()
    object Apps : SettingsPage()
    data class App(val appId: String) : SettingsPage()
    object History : SettingsPage()
    object Quiet : SettingsPage()
}

private const val MINUTES_PER_DAY = 24 * 60

/**
 * Notification settings with internal pages: main, apps, per-app detail, history, quiet hours.
 * Favorites sort first. Grouping by app is off by default. Back pops one page, then calls [onBack].
 */
@Composable
fun NotificationSettingsScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    remember(context) { NotificationSettingsStore.init(context) }
    val state by NotificationSettingsStore.state.collectAsState()
    var page by remember { mutableStateOf<SettingsPage>(SettingsPage.Main) }
    var confirmAppReset by remember(page) { mutableStateOf(false) }
    var query by remember(state.historyEnabled, state.hidePreview, page) { mutableStateOf("") }
    val deadline = (page as? SettingsPage.App)?.let { state.mutedUntil[it.appId] }
    var muted by remember(deadline) { mutableStateOf(deadline?.takeIf { it > System.currentTimeMillis() }) }
    LaunchedEffect(deadline) {
        if (deadline != null) {
            kotlinx.coroutines.delay((deadline - System.currentTimeMillis()).coerceAtLeast(0L))
            muted = null
        }
    }

    val goBack: () -> Unit = {
        when (page) {
            SettingsPage.Main -> onBack()
            is SettingsPage.App -> page = SettingsPage.Apps
            else -> page = SettingsPage.Main
        }
    }
    var pickingStart by remember { mutableStateOf<Boolean?>(null) }
    BackHandler(page != SettingsPage.Main) {
        if (pickingStart != null) pickingStart = null else goBack()
    }
    pickingStart?.let { start ->
        val q = state.quietHours
        val minutes = if (start) q.startMinute else q.endMinute
        TimePicker(initialTime = LocalTime.of(minutes / 60, minutes % 60), onTimePicked = {
            val selected = it.hour * 60 + it.minute
            if (start) setQuiet(q, startMinute = selected) else setQuiet(q, endMinute = selected)
            pickingStart = null
        })
        return
    }

    key(page) {
        ScalingLazyColumn(modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp)) {
            when (val current = page) {
                SettingsPage.Main -> mainPage(state, onOpen = { page = it }, goBack = goBack)
                SettingsPage.Apps -> appsPage(state, onOpen = { page = it }, goBack = goBack)
                is SettingsPage.App -> appPage(
                    state, current.appId, muted,
                    confirmReset = confirmAppReset,
                    onConfirmReset = { confirmAppReset = true },
                    goBack = goBack
                )
                SettingsPage.History -> historyPage(state, query, onQuery = { query = it }, goBack = goBack)
                SettingsPage.Quiet -> quietPage(state, goBack = goBack) { pickingStart = it }
            }
        }
    }
}

private fun ScalingLazyListScope.mainPage(
    state: NotificationSettingsState,
    onOpen: (SettingsPage) -> Unit,
    goBack: () -> Unit
) {
    item { Title(say(R.string.alerts_title), Ink.Orange) }
    item {
        Button(onClick = { onOpen(SettingsPage.Apps) }, modifier = Modifier.fillMaxWidth(), color = Ink.FillBlue) {
            Text(say(R.string.alerts_apps))
        }
    }
    item {
        Button(onClick = { onOpen(SettingsPage.History) }, modifier = Modifier.fillMaxWidth()) {
            Text(say(R.string.alerts_history))
        }
    }
    item {
        SwitchButton(state.historyEnabled, { NotificationSettingsStore.setHistoryEnabled(it) }, Modifier.fillMaxWidth()) { Text(say(R.string.alerts_session)) }
    }
    item {
        SwitchButton(state.hidePreview, { NotificationSettingsStore.setHidePreview(it) }, Modifier.fillMaxWidth()) { Text(say(R.string.alerts_hide)) }
    }
    item {
        SwitchButton(state.grouped, { NotificationSettingsStore.setGrouped(it) }, Modifier.fillMaxWidth()) { Text(say(R.string.alerts_group)) }
    }
    item {
        SwitchButton(state.calmChats, { NotificationSettingsStore.setCalmChats(it) }, Modifier.fillMaxWidth()) { Text(say(R.string.alerts_calm)) }
    }
    item {
        SwitchButton(state.phoneLeft, { NotificationSettingsStore.setPhoneLeft(it) }, Modifier.fillMaxWidth()) { Text(say(R.string.alerts_left)) }
    }
    item {
        Button(onClick = { onOpen(SettingsPage.Quiet) }, modifier = Modifier.fillMaxWidth()) {
            val q = state.quietHours
            Text(say(R.string.alerts_quiet_value, onOff(q.enabled && q.startMinute != q.endMinute)))
        }
    }
    item { Button(onClick = goBack) { Text(say(R.string.back)) } }
}

private fun ScalingLazyListScope.appsPage(
    state: NotificationSettingsState,
    onOpen: (SettingsPage) -> Unit,
    goBack: () -> Unit
) {
    item { Hint(say(R.string.alerts_apps_hint)) }
    if (state.knownApps.isEmpty()) item { Hint(say(R.string.alerts_apps_none)) }
    val sorted = state.knownApps.entries
        .sortedWith(compareBy({ it.key !in state.favorites }, { it.value.lowercase() }))
    if (state.grouped) {
        val favs = sorted.filter { it.key in state.favorites }
        val others = sorted.filter { it.key !in state.favorites }
        if (favs.isNotEmpty()) {
            item { Heading(say(R.string.alerts_favorites)) }
            appRows(favs, state, onOpen)
        }
        if (others.isNotEmpty()) {
            item { Heading(say(R.string.alerts_other_apps)) }
            appRows(others, state, onOpen)
        }
    } else {
        appRows(sorted, state, onOpen)
    }
    item { Button(onClick = goBack) { Text(say(R.string.back)) } }
}

private fun ScalingLazyListScope.appRows(
    apps: List<Map.Entry<String, String>>,
    state: NotificationSettingsState,
    onOpen: (SettingsPage) -> Unit
) {
    items(apps.size, key = { apps[it].key }) { index ->
        val (appId, appName) = apps[index]
        val mode = state.modes[appId] ?: AppAlertMode.ALLOW
        val star = if (appId in state.favorites) "* " else ""
        LocalActionRow(appId, "reset", { NotificationSettingsStore.resetApp(appId) },
            favorite = { NotificationSettingsStore.setFavorite(appId, appId !in state.favorites) }) {
            Button(onClick = { onOpen(SettingsPage.App(appId)) }, modifier = Modifier.fillMaxWidth()) {
                Text("$star$appName: ${modeLabel(mode)}")
            }
        }
    }
}

private fun ScalingLazyListScope.appPage(
    state: NotificationSettingsState,
    appId: String,
    mutedUntil: Long?,
    confirmReset: Boolean,
    onConfirmReset: () -> Unit,
    goBack: () -> Unit
) {
    val appName = state.knownApps[appId] ?: appId
    val mode = state.modes[appId] ?: AppAlertMode.ALLOW
    val isFavorite = appId in state.favorites
    val haptic = state.haptics[appId] ?: AppHaptic.DEFAULT

    item { Title(appName, Ink.Orange) }
    item {
        Button(
            onClick = { NotificationSettingsStore.setFavorite(appId, !isFavorite) },
            modifier = Modifier.fillMaxWidth().switchSemantics(isFavorite)
        ) {
            Text(say(R.string.alerts_favorite_value, onOff(isFavorite)))
        }
    }
    item {
        Hint(say(R.string.alerts_favorite_hint))
    }
    for (choice in AppAlertMode.entries) {
        item {
            RadioButton(mode == choice, { NotificationSettingsStore.setMode(appId, choice) }, Modifier.fillMaxWidth()) {
                Text(modeLabel(choice))
            }
        }
    }
    if (mutedUntil != null) {
        item {
            Button(
                onClick = { NotificationSettingsStore.mute(appId, 0) },
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(say(R.string.alerts_unmute, timeLabel(mutedUntil)))
            }
        }
    } else {
        item { Heading(say(R.string.alerts_timed)) }
        for (minutes in listOf(15, 60, 480)) {
            item {
                Button(
                    onClick = { NotificationSettingsStore.mute(appId, minutes) },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(say(R.string.alerts_mute, muteLabel(minutes)))
                }
            }
        }
    }
    item { Heading(say(R.string.alerts_haptic)) }
    for (choice in AppHaptic.entries) {
        item {
            RadioButton(haptic == choice, { NotificationSettingsStore.setHaptic(appId, choice) }, Modifier.fillMaxWidth()) {
                Text(hapticLabel(choice))
            }
        }
    }
    item { Hint(say(R.string.alerts_system_hint)) }
    item {
        Button(
            onClick = {
                if (!confirmReset) onConfirmReset() else {
                    NotificationSettingsStore.resetApp(appId)
                    goBack()
                }
            },
            modifier = Modifier.fillMaxWidth()
        ) {
            Text(if (confirmReset) say(R.string.alerts_reset_confirm) else say(R.string.alerts_reset))
        }
    }
    item { Button(onClick = goBack) { Text(say(R.string.back)) } }
}

private fun ScalingLazyListScope.historyPage(
    state: NotificationSettingsState,
    query: String,
    onQuery: (String) -> Unit,
    goBack: () -> Unit
) {
    item { Title(say(R.string.alerts_history), Ink.Orange) }
    if (!state.historyEnabled) {
        item { Hint(say(R.string.alerts_history_off)) }
    } else {
        item {
            Button(
                onClick = { NotificationSettingsStore.clearHistory() },
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(say(R.string.alerts_history_clear))
            }
        }
        item { Heading(say(R.string.alerts_history_search)) }
        item {
            BasicTextField(
                value = query,
                textStyle = androidx.compose.ui.text.TextStyle(color = androidx.compose.ui.graphics.Color.White),
                onValueChange = { onQuery(it.take(NotificationHistory.MAX_QUERY_LENGTH)) },
                singleLine = true,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 8.dp)
                    .card()
                    .padding(8.dp)
            )
        }
        val results = filterHistory(state.history, query)
        if (state.grouped) {
            val groups = groupHistory(results, state.favorites)
            for (group in groups) {
                item { Heading(group.first().appName) }
                historyRows(group)
            }
        } else {
            val flat = results.sortedBy { it.appId !in state.favorites }
            historyRows(flat)
        }
    }
    item { Button(onClick = goBack) { Text(say(R.string.back)) } }
}

private fun ScalingLazyListScope.historyRows(entries: List<HistoryEntry>) {
    items(entries.size, key = { entries[it].uid }) { index ->
        val e = entries[index]
        val uid = e.uid
        val time = e.timeMs
        LocalActionRow(uid to time, "remove", { NotificationSettingsStore.removeHistoryEntry(uid, time) }) { remove ->
            Column(modifier = Modifier.fillMaxWidth().card(Ink.Orange).padding(horizontal = 12.dp, vertical = 8.dp)) {
                Text("${e.appName}: ${e.title}")
                if (e.body.isNotEmpty()) Text(e.body)
                Button(
                    onClick = remove,
                    modifier = Modifier.fillMaxWidth().semantics {
                        contentDescription = say(R.string.alerts_remove_from, e.appName)
                    }
                ) { Text(say(R.string.alerts_remove)) }
            }
        }
    }
}

private fun ScalingLazyListScope.quietPage(
    state: NotificationSettingsState,
    goBack: () -> Unit,
    pick: (Boolean) -> Unit
) {
    val q = state.quietHours
    item { Title(say(R.string.alerts_quiet), Ink.Blue) }
    item {
        Button(
            onClick = { NotificationSettingsStore.setQuietHours(QuietHours(!q.enabled, q.startMinute, q.endMinute)) },
            modifier = Modifier.fillMaxWidth().switchSemantics(q.enabled)
        ) {
            Text(say(R.string.alerts_quiet_value, onOff(q.enabled)))
        }
    }
    item { Button(onClick = { pick(true) }) { Text(say(R.string.alerts_quiet_start, clockLabel(q.startMinute))) } }
    item { Button(onClick = { pick(false) }) { Text(say(R.string.alerts_quiet_end, clockLabel(q.endMinute))) } }
    item {
        Text(
            say(R.string.alerts_quiet_hint),
            modifier = Modifier.padding(horizontal = 8.dp)
        )
    }
    item { Button(onClick = goBack) { Text(say(R.string.back)) } }
}

private fun setQuiet(q: QuietHours, startMinute: Int = q.startMinute, endMinute: Int = q.endMinute) {
    NotificationSettingsStore.setQuietHours(QuietHours(q.enabled, startMinute, endMinute))
}

private fun clockLabel(minuteOfDay: Int): String =
    "%02d:%02d".format(minuteOfDay / 60, minuteOfDay % 60)

private fun timeLabel(epochMs: Long): String {
    val t = java.time.Instant.ofEpochMilli(epochMs).atZone(java.time.ZoneId.systemDefault()).toLocalTime()
    return "%02d:%02d".format(t.hour, t.minute)
}

private fun muteLabel(minutes: Int): String = when (minutes) {
    60 -> "1 h"
    480 -> "8 h"
    else -> "$minutes min"
}

private fun hapticLabel(haptic: AppHaptic): String = when (haptic) {
    AppHaptic.DEFAULT -> say(R.string.haptic_default)
    AppHaptic.SHORT -> say(R.string.haptic_short)
    AppHaptic.DOUBLE -> say(R.string.haptic_double)
    AppHaptic.OFF -> say(R.string.off)
}

private fun onOff(on: Boolean): String = if (on) say(R.string.on) else say(R.string.off)

/** Exposes a toggle button as a switch to accessibility services, with its on/off state. */
private fun Modifier.switchSemantics(on: Boolean): Modifier = this.semantics {
    role = Role.Switch
    stateDescription = onOff(on)
}

internal fun modeLabel(mode: AppAlertMode): String = when (mode) {
    AppAlertMode.ALLOW -> say(R.string.alert_allow)
    AppAlertMode.SILENT -> say(R.string.alert_silent)
    AppAlertMode.BLOCK -> say(R.string.alert_block)
}
