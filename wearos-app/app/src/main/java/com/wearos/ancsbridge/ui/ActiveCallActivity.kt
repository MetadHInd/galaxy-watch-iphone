package com.wearos.ancsbridge.ui

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.Text
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.ancs.AncsService
import com.wearos.ancsbridge.ancs.NotificationActionReceiver
import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.calls.HandsFreePhone
import com.wearos.ancsbridge.ui.theme.AncsBridgeTheme

/**
 * Small screen for a call in progress. Its one job is to hang up.
 *
 * Opened from the ongoing activity chip for a call on the iPhone, where ANCS offers nothing but the
 * notification's negative action ("End Call"), or after answering on the watch through hands-free.
 */
class ActiveCallActivity : ComponentActivity() {

    companion object {
        const val EXTRA_CALLER_NAME = "caller_name"
        const val EXTRA_NOTIFICATION_UID = "notification_uid"
        const val EXTRA_END_LABEL = "end_label"
        /** The call was answered here: its audio is on the watch. */
        const val EXTRA_ON_WATCH = "on_watch"
        private const val CALL_POLL_MS = 1_000L

        /** Sent by AncsService when the iPhone removes the active-call notification. */
        const val ACTION_ACTIVE_CALL_ENDED = "com.wearos.ancsbridge.ACTIVE_CALL_ENDED"
    }

    private val callEndedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            finish()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val callerName = intent.getStringExtra(EXTRA_CALLER_NAME).orEmpty()
        val notificationUid = intent.getLongExtra(EXTRA_NOTIFICATION_UID, -1)
        val endLabel = intent.getStringExtra(EXTRA_END_LABEL) ?: "End Call"

        val onWatch = intent.getBooleanExtra(EXTRA_ON_WATCH, false)
        val phone = HandsFreePhone(applicationContext)
        if (onWatch) lifecycleScope.launch {
            // Telecom needs a moment to move from ringing to active, so one empty reading is not the end
            var missing = 0
            while (missing < 3) {
                delay(CALL_POLL_MS)
                missing = if (phone.hasCall()) 0 else missing + 1
            }
            finish()
        }

        registerReceiver(
            callEndedReceiver,
            IntentFilter(ACTION_ACTIVE_CALL_ENDED),
            RECEIVER_NOT_EXPORTED
        )

        setContent {
            AncsBridgeTheme {
                ActiveCallScreen(
                    callerName = callerName,
                    endLabel = endLabel,
                    onWatch = onWatch,
                    onEndCall = {
                        if (onWatch && phone.end()) {
                            finish()
                            return@ActiveCallScreen
                        }
                        if (notificationUid != -1L) {
                            startService(
                                Intent(this, AncsService::class.java).apply {
                                    action = AncsService.ACTION_PERFORM_NOTIFICATION_ACTION
                                    putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_UID, notificationUid)
                                    putExtra(AncsService.EXTRA_ACTION_ID, AncsConstants.ACTION_NEGATIVE)
                                }
                            )
                        }
                        finish()
                    }
                )
            }
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        try {
            unregisterReceiver(callEndedReceiver)
        } catch (_: IllegalArgumentException) { }
    }
}

@Composable
fun ActiveCallScreen(
    callerName: String,
    endLabel: String,
    onWatch: Boolean = false,
    onEndCall: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = callerName.ifBlank { "Call" },
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )

        Spacer(modifier = Modifier.height(2.dp))

        Text(
            text = if (onWatch) "On watch" else "On iPhone",
            fontSize = 13.sp,
            color = Color(0xFF22C55E),
            textAlign = TextAlign.Center
        )

        Spacer(modifier = Modifier.height(12.dp))

        // 64dp hang-up target, centred for round faces.
        Button(
            onClick = onEndCall,
            modifier = Modifier.size(64.dp),
            shape = CircleShape,
            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFEF4444))
        ) {
            Icon(
                painter = painterResource(id = R.drawable.ic_call_decline),
                contentDescription = endLabel,
                modifier = Modifier.size(28.dp),
                tint = Color.White
            )
        }
    }
}
