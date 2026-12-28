package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import com.wearos.ancsbridge.voice.VoiceReply
import android.Manifest
import android.app.RemoteInput
import android.content.Intent
import android.content.pm.PackageManager
import android.text.format.DateFormat
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.input.RemoteInputIntentHelper
import com.wearos.ancsbridge.ancs.AncsService
import com.wearos.ancsbridge.ancs.ChatPage
import com.wearos.ancsbridge.ancs.MessageReply
import com.wearos.ancsbridge.ancs.NotificationActionReceiver
import java.util.Date

/** Each person of a group keeps their color. All of them readable on a gray bubble. */
private val Names = listOf(Color(0xFF64ABFF), Color(0xFF5DD879), Color(0xFFFFB340), Color(0xFFFF8A80), Color(0xFFD0A2FF), Color(0xFF5FD6E0), Color(0xFFFF9CCB))
private const val REPLY = "reply"

/** A whole chat to read in one go, oldest first: all of it is unread. */
@Composable
internal fun ChatScreen(back: () -> Unit) {
    val page = ChatPage.open
    val context = LocalContext.current
    // The activity's: that of this page has already ended when it closes
    val life = (LocalActivity.current as? LifecycleOwner)?.lifecycle
    val state = rememberScalingLazyListState(initialCenterItemIndex = 1)
    DisposableEffect(Unit) {
        // Left by the wearer, it was read. Closed by the system, what came meanwhile keeps its card
        val turn = ChatPage.open?.turn ?: 0
        onDispose { AncsService.closeChat(turn, read = life?.currentState?.isAtLeast(Lifecycle.State.RESUMED) == true) }
    }
    val answer = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val text = result.data?.let(RemoteInput::getResultsFromIntent)?.getCharSequence(REPLY)?.toString().orEmpty()
        val to = ChatPage.open ?: return@rememberLauncherForActivityResult
        val payload = MessageReply.build(to.app, to.answerTo, text) ?: return@rememberLauncherForActivityResult
        context.startService(Intent(context, AncsService::class.java).setAction(AncsService.ACTION_SEND_MESSAGE_REPLY)
            .putExtra(NotificationActionReceiver.EXTRA_CARD, to.card).putExtra(AncsService.EXTRA_QUICK_REPLY_TEXT, payload))
    }
    val microphone = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { VoiceReply.record(context) }
    DisposableEffect(life) {
        // Off the screen Android mutes the microphone: what was said until then is kept
        val watcher = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_STOP) VoiceReply.finish(context) }
        life?.addObserver(watcher)
        onDispose {
            life?.removeObserver(watcher)
            if (VoiceReply.step !is VoiceReply.Step.Sending) VoiceReply.discard(context)
        }
    }
    val voice = VoiceReply.step
    if (page != null && voice != VoiceReply.Step.Idle) {
        VoicePanel(page.name.ifEmpty { page.answerTo }, MessageReply.code(page.app).orEmpty(), MessageReply.recipient(page.answerTo), voice)
        return
    }
    ScreenScaffold(scrollState = state) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize().padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item { Title(page?.name?.ifEmpty { null } ?: say(R.string.channel_messages), Ink.Green) }
            if (page == null) {
                item { Hint(say(R.string.chat_gone)) }
                item { WideButton(say(R.string.route_done), run = back) }
                return@ScalingLazyColumn
            }
            items(page.runs) { Bubble(it, page.isGroup) }
            if (MessageReply.supports(page.app)) item {
                WideButton(say(R.string.guide_reply), Ink.FillGreen) {
                    val intent = RemoteInputIntentHelper.createActionRemoteInputIntent()
                    RemoteInputIntentHelper.putRemoteInputsExtra(intent, listOf(RemoteInput.Builder(REPLY).setLabel(say(R.string.guide_reply)).build()))
                    runCatching { answer.launch(intent) }
                }
            }
            if (MessageReply.supports(page.app)) item {
                WideButton(say(R.string.voice_record), Ink.Green) {
                    if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) VoiceReply.record(context)
                    else microphone.launch(Manifest.permission.RECORD_AUDIO)
                }
            }
        }
    }
}

@Composable
private fun Bubble(run: ChatPage.Run, named: Boolean) {
    val time = DateFormat.getTimeFormat(LocalContext.current).format(Date(run.lines.last().time))
    val tone = Names[Math.floorMod(run.sender.hashCode(), Names.size)]
    Column(Modifier.fillMaxWidth().card(if (named) tone else Ink.FillGreen, 18.dp)
        .padding(horizontal = 12.dp, vertical = 8.dp).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(5.dp)) {
        if (named) Text(run.sender, color = tone, fontSize = 14.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold)
        run.lines.forEach { Text(it.text, fontSize = 16.sp, lineHeight = 20.sp) }
        Text(time, color = Ink.Quiet, fontSize = 12.sp, lineHeight = 14.sp)
    }
}
