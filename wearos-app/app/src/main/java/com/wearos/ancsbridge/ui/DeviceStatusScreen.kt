package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.model.ConnectionState
import com.wearos.ancsbridge.viewmodel.MainViewModel

private val Muted = Ink.Quiet
private val Good = Ink.Green
private val Warn = Ink.Orange
private val ButtonBg = Ink.Key

/**
 * Device Status: truthful link, health readiness, local battery and buffered health rows.
 * Sync Now only reaches a live, negotiated session; offline never claims a sync happened.
 * Battery and pending rows are lifecycle-aware flows: collected only while the screen is started.
 * Manual Refresh and Sync Now re-key the flows to re-read immediately.
 */
@Composable
fun DeviceStatusScreen(viewModel: MainViewModel, onBack: () -> Unit) {
    val connectionState by viewModel.connectionState.collectAsStateWithLifecycle()
    val healthReady by viewModel.healthControlReady.collectAsStateWithLifecycle()

    var refreshKey by remember { mutableIntStateOf(0) }
    var syncMessage by remember { mutableStateOf<String?>(null) }
    var btSettingsFailed by remember { mutableStateOf(false) }

    val pendingFlow = remember(viewModel, refreshKey) { viewModel.observeBufferedHealthCount() }
    val batteryFlow = remember(viewModel, refreshKey) { viewModel.observeWatchBattery() }
    // Null = not loaded yet; Reading(null) = unavailable.
    val pendingReading by pendingFlow.collectAsStateWithLifecycle<MainViewModel.Reading<Int>?>(initialValue = null)
    val batteryReading by batteryFlow.collectAsStateWithLifecycle<MainViewModel.Reading<MainViewModel.WatchBattery>?>(initialValue = null)

    val connected = connectionState is ConnectionState.Connected
    val connecting = connectionState is ConnectionState.Connecting || connectionState is ConnectionState.Bonding
    val bonded = viewModel.hasBondedIPhone()
    val context = LocalContext.current
    val listState = rememberScalingLazyListState()

    ScreenScaffold(scrollState = listState) { contentPadding ->
        ScalingLazyColumn(
            state = listState,
            contentPadding = contentPadding,
            modifier = Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            item { Title(say(R.string.status_title)) }

            // Link card
            item {
                val (title, detail, color) = when {
                    connected -> Triple(
                        say(R.string.status_connected, (connectionState as ConnectionState.Connected).deviceName ?: "iPhone"),
                        if (healthReady) say(R.string.status_health_ready) else say(R.string.status_health_wait),
                        if (healthReady) Good else Warn
                    )
                    connecting -> Triple(say(R.string.connecting), say(R.string.status_setting_up), Warn)
                    connectionState is ConnectionState.Error ->
                        Triple(say(R.string.status_offline), (connectionState as ConnectionState.Error).message, Warn)
                    connectionState is ConnectionState.Disconnected ->
                        Triple(say(R.string.status_offline), (connectionState as ConnectionState.Disconnected).reason ?: say(R.string.status_out_of_range), Warn)
                    else -> Triple(say(R.string.status_offline), say(R.string.status_no_link), Muted)
                }
                StatusCard(say(R.string.status_link), title, detail, color)
            }

            // Paired iPhone card
            item {
                val name = (connectionState as? ConnectionState.Connected)?.deviceName
                StatusCard(
                    say(R.string.status_paired_iphone),
                    when {
                        name != null -> name
                        bonded -> say(R.string.status_paired)
                        else -> say(R.string.status_not_paired)
                    },
                    if (bonded) say(R.string.status_paired_here) else say(R.string.status_pair_home),
                    if (bonded) Good else Muted
                )
            }

            // Local battery card
            item {
                val text = when (val r = batteryReading) {
                    null -> say(R.string.status_checking)
                    else -> r.value?.let { say(if (it.charging) R.string.status_battery_charging else R.string.status_battery_value, it.percent) } ?: say(R.string.status_unavailable)
                }
                StatusCard(say(R.string.status_battery), text, null, Muted)
            }

            // Buffered health rows card
            item {
                val text = when (val r = pendingReading) {
                    null -> say(R.string.status_checking)
                    else -> r.value?.let { say(R.string.status_records_value, it) } ?: say(R.string.status_unavailable)
                }
                StatusCard(say(R.string.status_records), text, null, Muted)
            }

            // Sync Now (connected session only)
            if (connected) {
                item {
                    Button(
                        onClick = {
                            syncMessage = if (viewModel.requestHealthSync())
                                say(R.string.status_sync_asked)
                            else say(R.string.status_sync_not_ready)
                            refreshKey++
                        },
                        enabled = healthReady,
                        modifier = Modifier.fillMaxWidth(0.9f).height(52.dp)
                    ) { Text(say(R.string.status_sync), fontSize = 16.sp) }
                }
            }

            syncMessage?.let { msg ->
                item {
                    Text(msg, fontSize = 13.sp, color = Muted, textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 16.dp))
                }
            }

            // Offline guidance and manual reconnect
            if (!connected && !connecting) {
                item {
                    Text(
                        if (bonded)
                            say(R.string.status_help_link)
                        else say(R.string.status_help_pair),
                        fontSize = 13.sp, color = Muted, textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 16.dp)
                    )
                }
                if (bonded) {
                    item {
                        Button(
                            onClick = { viewModel.startService() },
                            modifier = Modifier.fillMaxWidth(0.9f).height(52.dp)
                        ) { Text(say(R.string.status_reconnect), fontSize = 16.sp) }
                    }
                }
            }

            // Bluetooth settings link. Falls back to guidance when no settings activity resolves.
            item {
                Button(
                    onClick = {
                        btSettingsFailed = !openBluetoothSettings(context)
                    },
                    modifier = Modifier.fillMaxWidth(0.9f).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = ButtonBg)
                ) { Text(say(R.string.status_bluetooth), fontSize = 16.sp) }
            }
            if (btSettingsFailed) {
                item {
                    Text(
                        say(R.string.status_bluetooth_hint),
                        fontSize = 13.sp, color = Warn, textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 16.dp)
                    )
                }
            }

            item {
                Button(
                    onClick = { refreshKey++ },
                    modifier = Modifier.fillMaxWidth(0.9f).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = ButtonBg)
                ) { Text(say(R.string.status_refresh), fontSize = 16.sp) }
            }
            item {
                Button(
                    onClick = onBack,
                    modifier = Modifier.fillMaxWidth(0.9f).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = ButtonBg)
                ) { Text(say(R.string.back), fontSize = 16.sp) }
            }
            item { Spacer(modifier = Modifier.height(8.dp)) }
        }
    }
}

/** Opens the watch's Bluetooth settings. Returns false when no activity can handle it. */
private fun openBluetoothSettings(context: android.content.Context): Boolean {
    return try {
        context.startActivity(
            Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }
}

@Composable
private fun StatusCard(title: String, detail: String, detailNote: String?, color: Color) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .fillMaxWidth(0.9f)
            .padding(vertical = 4.dp)
            .card(color)
            .padding(horizontal = 10.dp, vertical = 8.dp)
    ) {
        Text(title, fontSize = 13.sp, color = Muted, textAlign = TextAlign.Center)
        Text(detail, fontSize = 17.sp, fontWeight = FontWeight.Medium, color = color, textAlign = TextAlign.Center)
        detailNote?.let {
            Text(it, fontSize = 13.sp, color = Muted, textAlign = TextAlign.Center)
        }
    }
}
