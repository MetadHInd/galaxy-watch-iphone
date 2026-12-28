package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CameraAlt
import androidx.wear.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import com.wearos.ancsbridge.ui.PaintButton as Button
import com.wearos.ancsbridge.ui.Heading
import com.wearos.ancsbridge.ui.Ink
import com.wearos.ancsbridge.ui.Motif
import com.wearos.ancsbridge.ui.Title
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text

private val Muted = Ink.Quiet

/** Rotary travel (px) per zoom step; keeps one detent from jumping several factors. */
private const val ROTARY_STEP_PX = 40f

@Composable
fun ToolsScreen(page: String = "tools", onBack: () -> Unit) {
    var timer by remember { mutableIntStateOf(0) }
    var count by remember { mutableIntStateOf(1) }
    val pending = WatchTools.outstanding.containsValue(WatchTools.LABEL_CAPTURE)
    val zoomPending = WatchTools.outstanding.containsValue(WatchTools.LABEL_ZOOM)
    val flashPending = WatchTools.outstanding.containsValue(WatchTools.LABEL_FLASH)
    val videoStarting = WatchTools.outstanding.containsValue(WatchTools.LABEL_VIDEO)
    val videoStopping = WatchTools.outstanding.containsValue(WatchTools.LABEL_VIDEO_STOP)
    val extras = WatchTools.canExtras()
    val listState = rememberScalingLazyListState()
    ScreenScaffold(scrollState = listState) { contentPadding ->
        ScalingLazyColumn(
            state = listState,
            contentPadding = contentPadding,
            modifier = Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            item { Title(when (page) { "camera" -> say(R.string.home_camera); "find" -> say(R.string.tile_find); else -> say(R.string.more_tools) }, when (page) { "camera" -> Color(0xFFB794F6); "find" -> Ink.Orange; else -> Ink.Blue }) }
            item {
                Text(
                    WatchTools.statusText,
                    modifier = Modifier.padding(horizontal = 18.dp),
                    textAlign = TextAlign.Center,
                    fontSize = 15.sp
                )
            }
            if (WatchTools.helloId != 0L && !WatchTools.allows(WatchTools.MASK_TRUSTED)) {
                item {
                    Text(
                        say(R.string.tools_code, WatchTools.helloId),
                        modifier = Modifier.padding(horizontal = 18.dp),
                        textAlign = TextAlign.Center,
                        fontSize = 14.sp
                    )
                }
            }
            WatchTools.lastResult?.let { result ->
                item {
                    Text(
                        result,
                        modifier = Modifier.padding(horizontal = 18.dp),
                        textAlign = TextAlign.Center,
                        fontSize = 14.sp
                    )
                }
            }
            if (page != "camera" && (WatchTools.ringLocal || WatchTools.ringRemote)) {
                item {
                    Text(say(R.string.tools_ringing), textAlign = TextAlign.Center, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                }
            }
            if (page == "find") {
                if (!WatchTools.canRing() && !WatchTools.ringRemote && !WatchTools.ringLocal) {
                    item {
                        Text(say(R.string.tools_enable_ring), textAlign = TextAlign.Center, fontSize = 14.sp,
                            modifier = Modifier.padding(horizontal = 18.dp))
                    }
                }
                findToggle()
                item { Button(onClick = onBack) { Text(say(R.string.back)) } }
                return@ScalingLazyColumn
            }
            if (WatchTools.countdownSeconds > 0) {
                item {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Text(
                            "${WatchTools.countdownSeconds}",
                            fontSize = 44.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.Center
                        )
                        Text(say(R.string.camera_countdown), fontSize = 14.sp, color = Muted, textAlign = TextAlign.Center)
                    }
                }
            }
            if (!WatchTools.canCapture()) {
                item { Text(say(R.string.camera_open), textAlign = TextAlign.Center, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 18.dp)) }
            } else if (pending) {
                item { Button(onClick = { WatchTools.startCancel() }) { Text(say(R.string.camera_cancel)) } }
            } else if (!WatchTools.cameraOccupied()) {
                item { Shutter(onClick = { WatchTools.startCapture(timer, count) }) }
                item {
                    Button(onClick = { timer = when (timer) { 0 -> 3; 3 -> 10; else -> 0 } }) {
                        Text(if (timer == 0) say(R.string.camera_timer_off) else say(R.string.camera_timer, timer))
                    }
                }
                item {
                    Button(onClick = { count = if (count == 1) 3 else 1 }) {
                        Text(if (count == 1) say(R.string.camera_single) else say(R.string.camera_burst))
                    }
                }
                item { Button(onClick = { WatchTools.startFlip() }) { Text(say(R.string.camera_flip)) } }
            }
            if (extras) {
                // Stop stays reachable while recording, even during a capture.
                if (WatchTools.isRecording || videoStarting) {
                    item {
                        Text(
                            when {
                                videoStopping -> say(R.string.camera_waiting_photos)
                                WatchTools.isRecording -> say(R.string.camera_recording)
                                else -> say(R.string.camera_waiting_video)
                            },
                            textAlign = TextAlign.Center,
                            fontSize = 15.sp
                        )
                    }
                    item {
                        Button(onClick = { WatchTools.stopVideo() }, enabled = !videoStopping) {
                            Text(if (videoStopping) say(R.string.camera_stopping) else say(R.string.camera_stop_video))
                        }
                    }
                }
                if (!WatchTools.cameraOccupied() && WatchTools.maxZoom > 1) {
                    item { ZoomControls(zoomPending) }
                }
                if (!WatchTools.cameraOccupied() && WatchTools.flashSupported) {
                    item {
                        Button(
                            onClick = { WatchTools.startFlash(!WatchTools.flashOn) },
                            enabled = !flashPending
                        ) {
                            Text(
                                when {
                                    flashPending -> say(R.string.camera_flash_wait)
                                    WatchTools.flashOn -> say(R.string.camera_flash_on)
                                    else -> say(R.string.camera_flash_off)
                                }
                            )
                        }
                    }
                }
                if (WatchTools.videoArmed && !WatchTools.cameraOccupied()) {
                    item {
                        Button(onClick = { WatchTools.startVideo() }, enabled = !WatchTools.cameraBusy) {
                            Text(say(R.string.camera_video))
                        }
                    }
                }
            }
            if (page == "camera") {
                item { Button(onClick = onBack) { Text(say(R.string.back)) } }
                return@ScalingLazyColumn
            }
            ringControls()
            item { Heading(say(R.string.contacts_title)) }
            if (WatchTools.contacts.isEmpty()) {
                item {
                    Text(say(R.string.tools_no_contacts), textAlign = TextAlign.Center, fontSize = 14.sp)
                }
            } else {
                items(WatchTools.contacts) { contact ->
                    Column(
                        modifier = Modifier.padding(horizontal = 18.dp),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Text(contact.name, textAlign = TextAlign.Center, fontSize = 15.sp)
                        Text(contact.number, textAlign = TextAlign.Center, fontSize = 14.sp)
                    }
                }
            }
            item { Button(onClick = onBack) { Text(say(R.string.back)) } }
        }
    }
}

/** Large central shutter. 72dp keeps a comfortable target on small round faces. */
@Composable
private fun Shutter(onClick: () -> Unit) {
    Button(
        onClick = onClick,
        modifier = Modifier.size(84.dp),
        color = Color(0xFF7C3AED), motif = Motif.BLADES
    ) {
        Icon(Icons.Rounded.CameraAlt, contentDescription = say(R.string.camera_take), tint = Color.White, modifier = Modifier.size(34.dp))
    }
}

/** Touch −/+ plus a rotary-focusable dial. Both paths clamp to 1..maxZoom and CAMERA rules. */
@Composable
private fun ZoomControls(zoomPending: Boolean) {
    val focus = remember { FocusRequester() }
    var rotaryAccum by remember { mutableFloatStateOf(0f) }
    val current = WatchTools.zoom.coerceAtLeast(1)
    val upper = WatchTools.maxZoom
    fun zoomBy(delta: Int) {
        val next = (current + delta).coerceIn(1, upper)
        if (next != current && !zoomPending) WatchTools.startZoom(next)
    }
    var adjusting by remember { mutableStateOf(false) }
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current

    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        Row(
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Button(
                onClick = { zoomBy(-1) },
                enabled = !zoomPending && current > 1,
                modifier = Modifier.size(48.dp),
            ) { Text("−", fontSize = 20.sp) }
            Spacer(Modifier.width(8.dp))
            Text(
                if (zoomPending) say(R.string.camera_zoom_wait) else "${current}x",
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                modifier = Modifier.width(42.dp)
            )
            Spacer(Modifier.width(8.dp))
            Button(
                onClick = { zoomBy(1) },
                enabled = !zoomPending && current < upper,
                modifier = Modifier.size(48.dp),
            ) { Text("+", fontSize = 20.sp) }
        }
        // Only take rotary focus after explicit activation.
        Box(
            modifier = Modifier
                .fillMaxWidth(0.8f)
                .height(48.dp)
                .focusRequester(focus)
                .onRotaryScrollEvent { event ->
                    if (!adjusting) return@onRotaryScrollEvent false
                    rotaryAccum += event.verticalScrollPixels
                    if (rotaryAccum >= ROTARY_STEP_PX) {
                        rotaryAccum = 0f
                        zoomBy(1)
                    } else if (rotaryAccum <= -ROTARY_STEP_PX) {
                        rotaryAccum = 0f
                        zoomBy(-1)
                    }
                    true
                }
                .clickable {
                    adjusting = !adjusting
                    rotaryAccum = 0f
                    if (adjusting) focus.requestFocus() else focusManager.clearFocus()
                }
                .focusable(),
            contentAlignment = Alignment.Center
        ) {
            Text(if (adjusting) say(R.string.camera_zoom_done) else say(R.string.camera_zoom_bezel), color = Muted, textAlign = TextAlign.Center)
        }
    }
}

/** One toggle: ring when idle, stop when ringing. Stop always reaches the phone. */
private fun androidx.wear.compose.foundation.lazy.ScalingLazyListScope.findToggle() {
    val ringing = WatchTools.ringLocal || WatchTools.ringRemote
    item {
        if (ringing) {
            Button(
                onClick = { WatchTools.stopAllAlerts() },
                color = Ink.FillRed, motif = Motif.RIPPLES,
                modifier = Modifier.size(width = 160.dp, height = 72.dp)
            ) { Text(say(R.string.find_stop)) }
        } else {
            Button(
                onClick = { WatchTools.startRemoteRing() },
                enabled = WatchTools.canRing(), color = Color(0xFFB45309), motif = Motif.RIPPLES,
                modifier = Modifier.size(width = 160.dp, height = 72.dp)
            ) { Text(say(R.string.find_ring)) }
        }
    }
}

private fun androidx.wear.compose.foundation.lazy.ScalingLazyListScope.ringControls() {
    item {
        Button(onClick = { WatchTools.startRemoteRing() }, enabled = WatchTools.canRing()) { Text(say(R.string.find_ring)) }
    }
    item {
        Button(onClick = { WatchTools.stopAllAlerts() }, enabled = WatchTools.ringLocal || WatchTools.ringRemote) {
            Text(say(R.string.find_stop_alerts))
        }
    }
}
