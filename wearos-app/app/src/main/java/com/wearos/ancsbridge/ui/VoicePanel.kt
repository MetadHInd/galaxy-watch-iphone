package com.wearos.ancsbridge.ui

import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import com.wearos.ancsbridge.voice.VoiceReply
import kotlinx.coroutines.delay

/** Recording a reply: talk, stop, send. */
@Composable
internal fun VoicePanel(name: String, app: String, sender: String, step: VoiceReply.Step) {
    val context = LocalContext.current
    val view = LocalView.current
    val awake = step is VoiceReply.Step.Recording || step is VoiceReply.Step.Sending
    // Android turns the screen off in seconds, and the microphone with it
    DisposableEffect(awake) { view.keepScreenOn = awake; onDispose { view.keepScreenOn = false } }
    Column(Modifier.fillMaxSize().padding(horizontal = 26.dp), Arrangement.spacedBy(8.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(name, color = Ink.Quiet, fontSize = 14.sp, maxLines = 1)
        when (step) {
            is VoiceReply.Step.Recording -> {
                var seconds by remember(step) { mutableIntStateOf(0) }
                LaunchedEffect(step) { while (true) { seconds = ((SystemClock.elapsedRealtime() - step.since) / 1_000).toInt(); delay(1_000) } }
                Big(clock(seconds))
                Blot(Icons.Rounded.Stop, say(R.string.voice_stop), Color(0xFFE5484D), 84.dp) { VoiceReply.finish(context) }
            }
            is VoiceReply.Step.Ready -> {
                Big(clock(step.seconds))
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Blot(Icons.Rounded.Close, say(R.string.voice_discard), Ink.Key, 64.dp) { VoiceReply.discard(context) }
                    Blot(Icons.AutoMirrored.Rounded.Send, say(R.string.voice_send), Ink.FillGreen, 64.dp) { VoiceReply.send(app, sender) }
                }
            }
            is VoiceReply.Step.Sending -> {
                Big("${step.percent}%")
                Words(say(R.string.voice_sending))
                Blot(Icons.Rounded.Close, say(R.string.voice_discard), Ink.Key, 56.dp) { VoiceReply.discard(context) }
            }
            VoiceReply.Step.Sent -> {
                Words(say(R.string.voice_sent))
                Blot(Icons.Rounded.Check, say(R.string.route_done), Ink.FillGreen, 64.dp) { VoiceReply.discard(context) }
            }
            is VoiceReply.Step.Failed -> {
                Words(say(when (step.why) {
                    VoiceReply.Why.MICROPHONE -> R.string.voice_no_microphone
                    VoiceReply.Why.LINK -> R.string.voice_no_link
                    VoiceReply.Why.ALERTS_OFF -> R.string.voice_alerts_off
                }))
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Blot(Icons.Rounded.Close, say(R.string.voice_discard), Ink.Key, 56.dp) { VoiceReply.discard(context) }
                    if (VoiceReply.canRetry) Blot(Icons.Rounded.Refresh, say(R.string.voice_retry), Ink.FillGreen, 56.dp) { VoiceReply.send(app, sender) }
                    else Blot(Icons.Rounded.Mic, say(R.string.voice_record), Ink.FillGreen, 56.dp) { VoiceReply.record(context) }
                }
            }
            VoiceReply.Step.Idle -> {}
        }
    }
}

internal fun clock(seconds: Int): String = "%d:%02d".format(seconds / 60, seconds % 60)

@Composable
internal fun Big(text: String) = Text(text, fontSize = 32.sp, lineHeight = 36.sp, fontWeight = FontWeight.Bold)

@Composable
internal fun Words(text: String) = Text(text, fontSize = 15.sp, lineHeight = 18.sp, textAlign = TextAlign.Center)

/** A round button painted in its color. */
@Composable
internal fun Blot(image: ImageVector, name: String, color: Color, size: Dp, run: () -> Unit) =
    Box(Modifier.size(size).tap(run = run).painted(remember(color) { Pigment.of(color) }, name.hashCode(), spill = 4.dp), contentAlignment = Alignment.Center) {
        Icon(image, contentDescription = name, tint = Color.White, modifier = Modifier.size(size * 0.45f))
    }
