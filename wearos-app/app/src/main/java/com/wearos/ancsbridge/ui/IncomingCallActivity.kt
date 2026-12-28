package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.say
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.ancs.AncsService
import com.wearos.ancsbridge.ancs.NotificationActionReceiver
import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.ui.theme.AncsBridgeTheme

/**
 * Full-screen incoming call activity shown when ANCS reports an incoming call.
 * Shows caller name with Answer/Decline/Quick Reply buttons using Lucide icons.
 * Auto-dismisses when ANCS sends a REMOVE event for the call notification.
 */
class IncomingCallActivity : ComponentActivity() {

    companion object {
        const val EXTRA_CALLER_NAME = "caller_name"
        const val EXTRA_NOTIFICATION_UID = "notification_uid"
        const val EXTRA_APP_NAME = "app_name"
        const val ACTION_CALL_ENDED = "com.wearos.ancsbridge.CALL_ENDED"
        const val ACTION_CALL_ANSWERED = "com.wearos.ancsbridge.CALL_ANSWERED"
        const val ACTION_CALLER_NAME_UPDATED = "com.wearos.ancsbridge.CALLER_NAME_UPDATED"

        /** Auto-dismiss after this many ms if no ANCS event arrives */
        private const val AUTO_DISMISS_TIMEOUT_MS = 45_000L
        /** After call is answered on iPhone, auto-dismiss after this many ms */
        private const val ACTIVE_CALL_DISMISS_MS = 5_000L

        val QUICK_REPLIES = listOf(
            "Can't talk right now.",
            "Hey! Can't talk rn, what's up?",
            "I'll call you back shortly.",
            "In a meeting, will call later.",
            "Driving right now, will call later."
        )
    }

    private var notificationUid: Long = -1
    private var showingReplies = mutableStateOf(false)
    private var callerNameState = mutableStateOf(say(R.string.unknown_caller))
    private var appNameState = mutableStateOf(say(R.string.app_phone))
    /** true = call was answered on iPhone, show "Active on iPhone" UI */
    private var callAnsweredOnPhone = mutableStateOf(false)
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private val replyStore by lazy { CallReplyStore(applicationContext) }

    private val callEndedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                ACTION_CALL_ENDED -> finish()
                ACTION_CALL_ANSWERED -> {
                    // Call was answered on iPhone — transition to "active call" UI
                    callAnsweredOnPhone.value = true
                    // Auto-dismiss after a few seconds
                    handler.postDelayed({ finish() }, ACTIVE_CALL_DISMISS_MS)
                }
                ACTION_CALLER_NAME_UPDATED -> {
                    val name = intent.getStringExtra(EXTRA_CALLER_NAME)
                    if (!name.isNullOrEmpty()) {
                        callerNameState.value = name
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Show over lock screen and turn screen on
        setShowWhenLocked(true)
        setTurnScreenOn(true)

        // Dismiss the keyguard so the call screen is interactive
        val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        keyguardManager.requestDismissKeyguard(this, null)

        // Keep screen on while call screen is showing
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        callerNameState.value = intent.getStringExtra(EXTRA_CALLER_NAME) ?: say(R.string.unknown_caller)
        appNameState.value = intent.getStringExtra(EXTRA_APP_NAME) ?: say(R.string.app_phone)
        notificationUid = intent.getLongExtra(EXTRA_NOTIFICATION_UID, -1)

        val filter = IntentFilter().apply {
            addAction(ACTION_CALL_ENDED)
            addAction(ACTION_CALL_ANSWERED)
            addAction(ACTION_CALLER_NAME_UPDATED)
        }
        registerReceiver(callEndedReceiver, filter, RECEIVER_NOT_EXPORTED)
        catchUp()

        // Safety timeout: auto-dismiss if no ANCS REMOVE/MODIFIED arrives
        handler.postDelayed({ finish() }, AUTO_DISMISS_TIMEOUT_MS)

        setContent {
            AncsBridgeTheme {
                val showReplies by showingReplies
                val callerName by callerNameState
                val answeredOnPhone by callAnsweredOnPhone
                val appName by appNameState

                if (answeredOnPhone) {
                    CallActiveOnPhoneScreen(
                        callerName = callerName,
                        onDismiss = { finish() }
                    )
                } else if (showReplies) {
                    QuickReplyScreen(
                        callerName = callerName,
                        replies = remember(showReplies) { replyStore.load() },
                        onReplySelected = { reply ->
                            declineWithMessage(reply)
                        },
                        onBack = {
                            showingReplies.value = false
                        }
                    )
                } else {
                    IncomingCallScreen(
                        callerName = callerName,
                        appName = appName,
                        onAnswer = {
                            performAction(AncsConstants.ACTION_POSITIVE)
                            finish()
                        },
                        onDecline = {
                            performAction(AncsConstants.ACTION_NEGATIVE)
                            finish()
                        },
                        onQuickReply = {
                            showingReplies.value = true
                        }
                    )
                }
            }
        }
    }

    /** A new call while this screen is still up (singleInstance): start over with it. */
    /** Applies what happened to the call before this screen was listening. */
    private fun catchUp() {
        val call = AncsService.currentCall
        if (call == null || call.uid != notificationUid) finish()
        else callerNameState.value = call.caller
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handler.removeCallbacksAndMessages(null)
        callAnsweredOnPhone.value = false
        showingReplies.value = false
        callerNameState.value = intent.getStringExtra(EXTRA_CALLER_NAME) ?: say(R.string.unknown_caller)
        appNameState.value = intent.getStringExtra(EXTRA_APP_NAME) ?: say(R.string.app_phone)
        notificationUid = intent.getLongExtra(EXTRA_NOTIFICATION_UID, -1)
        handler.postDelayed({ finish() }, AUTO_DISMISS_TIMEOUT_MS)
        catchUp()
    }

    override fun onDestroy() {
        super.onDestroy()
        handler.removeCallbacksAndMessages(null)
        try {
            unregisterReceiver(callEndedReceiver)
        } catch (_: IllegalArgumentException) { }
    }

    private fun performAction(actionId: Int) {
        if (notificationUid == -1L) return
        val intent = Intent(this, AncsService::class.java).apply {
            action = AncsService.ACTION_PERFORM_NOTIFICATION_ACTION
            putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_UID, notificationUid)
            putExtra(AncsService.EXTRA_ACTION_ID, actionId)
        }
        startService(intent)
    }

    private fun declineWithMessage(message: String) {
        performAction(AncsConstants.ACTION_NEGATIVE)

        val intent = Intent(this, AncsService::class.java).apply {
            action = AncsService.ACTION_SEND_QUICK_REPLY
            putExtra(AncsService.EXTRA_QUICK_REPLY_TEXT, message)
            putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_UID, notificationUid)
            putExtra("caller_name", callerNameState.value)
        }
        startService(intent)

        finish()
    }
}

@Composable
fun IncomingCallScreen(
    callerName: String,
    appName: String,
    onAnswer: () -> Unit,
    onDecline: () -> Unit,
    onQuickReply: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = say(R.string.call_incoming_from, appName),
            maxLines = 1,
            fontSize = 14.sp,
            color = Ink.Quiet,
            textAlign = TextAlign.Center
        )

        Spacer(modifier = Modifier.height(4.dp))

        Text(
            text = callerName,
            fontSize = 22.sp,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 16.dp)
        )

        Spacer(modifier = Modifier.height(4.dp))

        // Keep both primary targets near the widest part of the round screen.
        Row(
            horizontalArrangement = Arrangement.Center,
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            // Decline button (red) — Lucide phone-off
            PaintButton(
                onClick = onDecline,
                modifier = Modifier.size(62.dp), motif = Motif.RIPPLES,
                color = Ink.FillRed
            ) {
                Icon(
                    painter = painterResource(id = R.drawable.ic_call_decline),
                    contentDescription = say(R.string.decline),
                    modifier = Modifier.size(26.dp),
                    tint = Color.White
                )
            }

            Spacer(modifier = Modifier.width(18.dp))

            // Answer button (green) — Lucide phone
            PaintButton(
                onClick = onAnswer,
                modifier = Modifier.size(62.dp), motif = Motif.RIPPLES,
                color = Ink.FillGreen
            ) {
                Icon(
                    painter = painterResource(id = R.drawable.ic_call_answer),
                    contentDescription = say(R.string.answer),
                    modifier = Modifier.size(26.dp),
                    tint = Color.White
                )
            }
        }

        Spacer(modifier = Modifier.height(2.dp))

        // Secondary target: quick reply, 52dp tall, below the primary pair.
        PaintButton(
            onClick = onQuickReply,
            modifier = Modifier.size(width = 96.dp, height = 52.dp),
            color = Ink.Key
        ) {
            Icon(
                painter = painterResource(id = R.drawable.ic_chat_reply),
                contentDescription = say(R.string.call_quick_reply),
                modifier = Modifier.fillMaxWidth().size(20.dp),
                tint = Color.White
            )
        }
    }
}

@Composable
fun QuickReplyScreen(
    callerName: String,
    replies: List<String>,
    onReplySelected: (String) -> Unit,
    onBack: () -> Unit
) {
    ScalingLazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .padding(8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        item {
            Text(
                text = say(R.string.call_decline_reply),
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                color = Color.White
            )
        }

        item {
            Text(
                text = callerName,
                fontSize = 14.sp,
                color = Ink.Quiet,
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }

        items(replies) { reply ->
            PaintButton(
                onClick = { onReplySelected(reply) },
                color = Ink.FillGreen,
                modifier = Modifier.fillMaxWidth(0.95f)
            ) {
                Text(
                    text = reply,
                    fontSize = 16.sp,
                    textAlign = TextAlign.Center
                )
            }
        }

        item {
            PaintButton(
                onClick = onBack,
                modifier = Modifier.fillMaxWidth(0.7f),
                color = Ink.Key
            ) {
                Text(say(R.string.back), fontSize = 16.sp, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

@Composable
fun CallActiveOnPhoneScreen(
    callerName: String,
    onDismiss: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            painter = painterResource(id = R.drawable.ic_call_answer),
            contentDescription = null,
            modifier = Modifier.size(28.dp),
            tint = Ink.Green
        )

        Spacer(modifier = Modifier.height(8.dp))

        Text(
            text = callerName,
            fontSize = 22.sp,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            maxLines = 2
        )

        Spacer(modifier = Modifier.height(4.dp))

        Text(
            text = say(R.string.call_on_iphone),
            fontSize = 14.sp,
            color = Ink.Green,
            textAlign = TextAlign.Center
        )

        Spacer(modifier = Modifier.height(12.dp))

        PaintButton(
            onClick = onDismiss,
            modifier = Modifier.fillMaxWidth(0.6f),
            color = Ink.Key
        ) {
            Text(say(R.string.call_dismiss), fontSize = 16.sp, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
}
