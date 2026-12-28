package com.wearos.ancsbridge.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import com.wearos.ancsbridge.voice.SharedPlayer
import kotlinx.coroutines.delay

/** An audio or a picture sent from the iPhone. */
@Composable
internal fun SharedScreen() {
    val context = LocalContext.current
    val shared = SharedPlayer.shared
    DisposableEffect(Unit) { onDispose { SharedPlayer.stop() } }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val picture = remember(shared) { shared?.takeIf { it.picture }?.let { BitmapFactory.decodeByteArray(it.data, 0, it.data.size) }?.asImageBitmap() }
        when {
            picture != null -> Image(picture, contentDescription = say(R.string.shared_picture), modifier = Modifier.fillMaxSize().padding(14.dp), contentScale = ContentScale.Fit)
            shared == null || shared.picture -> Hint(say(R.string.shared_gone))
            else -> Column(Modifier.padding(horizontal = 26.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                val playing = SharedPlayer.playing
                var now by remember(shared) { mutableIntStateOf(0) }
                LaunchedEffect(playing) { while (playing) { now = SharedPlayer.position(); delay(1_000) } }
                if (SharedPlayer.failed) Words(say(R.string.shared_unplayable))
                else Big(clock(if (playing) now else SharedPlayer.seconds))
                Blot(if (playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, say(if (playing) R.string.shared_pause else R.string.shared_play), Ink.FillGreen, 88.dp) { SharedPlayer.toggle(context) }
            }
        }
    }
}
