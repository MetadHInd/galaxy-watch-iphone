package com.wearos.ancsbridge.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** Holds what came from the iPhone and plays it, from memory. Android sends the sound to headphones if the watch has them. Main thread. */
internal object SharedPlayer {
    var shared by mutableStateOf<Shared?>(null)
        private set
    var playing by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var seconds by mutableIntStateOf(0)
        private set

    private var player: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null
    private var manager: AudioManager? = null

    fun take(new: Shared) {
        stop()
        failed = false
        shared = new
        // Its length, for the screen
        seconds = if (new.picture) 0 else MediaPlayer().run {
            try { setDataSource(Memory(new.data)); prepare(); duration.coerceAtLeast(0) / 1_000 } catch (_: Exception) { 0 } finally { release() }
        }
    }

    /** Seconds played so far, for the clock on the screen. */
    fun position(): Int = runCatching { (player?.currentPosition ?: 0) / 1_000 }.getOrDefault(0)

    fun toggle(context: Context) {
        val now = player
        if (now != null) {
            if (playing) now.pause() else if (focus(context)) now.start()
            playing = now.isPlaying
            return
        }
        val bytes = shared?.takeIf { !it.picture }?.data ?: return
        if (!focus(context)) return
        val new = MediaPlayer()
        try {
            new.setAudioAttributes(ATTRIBUTES)
            new.setDataSource(Memory(bytes))
            new.setOnCompletionListener { stop() }
            new.setOnErrorListener { _, _, _ -> stop(); failed = true; true }
            new.prepare()
            seconds = new.duration.coerceAtLeast(0) / 1_000
            new.start()
            player = new
            playing = true
        } catch (e: Exception) {
            Log.w("SharedPlayer", "The audio cannot be played: ${e.javaClass.simpleName}")
            new.release()
            stop()
            failed = true
        }
    }

    fun stop() {
        player?.release()
        player = null
        playing = false
        focus?.let { manager?.abandonAudioFocusRequest(it) }
        focus = null
    }

    private fun focus(context: Context): Boolean {
        if (focus != null) return true
        val audio = context.getSystemService(AudioManager::class.java)
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(ATTRIBUTES)
            // A call takes the sound
            .setOnAudioFocusChangeListener { if (it < 0) stop() }.build()
        if (audio.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        manager = audio
        focus = request
        return true
    }

    private val ATTRIBUTES: AudioAttributes by lazy {
        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    }

    private class Memory(private val bytes: ByteArray) : MediaDataSource() {
        override fun getSize(): Long = bytes.size.toLong()
        override fun close() {}
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position >= bytes.size) return -1
            val count = minOf(size, bytes.size - position.toInt())
            bytes.copyInto(buffer, offset, position.toInt(), position.toInt() + count)
            return count
        }
    }
}
