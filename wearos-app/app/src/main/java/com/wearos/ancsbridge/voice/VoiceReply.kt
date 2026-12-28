package com.wearos.ancsbridge.voice

import android.content.Context
import android.media.MediaRecorder
import android.os.SystemClock
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.wearos.ancsbridge.tools.ToolFrame
import com.wearos.ancsbridge.tools.WatchTools
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File

/** Records a reply with the microphone and hands it to the iPhone. Main thread. The microphone is on only while recording. */
internal object VoiceReply {
    sealed interface Step {
        data object Idle : Step
        data class Recording(val since: Long) : Step
        data class Ready(val seconds: Int) : Step
        data class Sending(val percent: Int) : Step
        /** On the iPhone, waiting for a tap. */
        data object Sent : Step
        data class Failed(val why: Why) : Step
    }

    enum class Why { MICROPHONE, LINK, ALERTS_OFF }

    var step by mutableStateOf<Step>(Step.Idle)
        private set

    private const val TAG = "VoiceReply"
    private const val ANSWER_MS = 15_000L
    const val RESULT_READY = 0
    const val RESULT_ALERTS_OFF = 1

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var recorder: MediaRecorder? = null
    private var audio: ByteArray? = null
    private var seconds = 0
    private var number = 0
    private var answer: CompletableDeferred<Int>? = null

    fun record(context: Context) {
        if (step is Step.Recording || step is Step.Sending) return
        audio = null
        val file = file(context)
        file.delete()
        val new = MediaRecorder(context)
        try {
            new.setAudioSource(MediaRecorder.AudioSource.MIC)
            new.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            new.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            new.setAudioChannels(1)
            new.setAudioSamplingRate(16_000)
            new.setAudioEncodingBitRate(24_000)
            new.setMaxDuration(VoiceNote.MAX_SECONDS * 1_000)
            new.setOnInfoListener { _, what, _ -> if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) finish(context) }
            new.setOutputFile(file)
            new.prepare()
            new.start()
            recorder = new
            step = Step.Recording(SystemClock.elapsedRealtime())
        } catch (e: Exception) {
            // No permission, or another app has the microphone
            Log.w(TAG, "The microphone did not start: ${e.javaClass.simpleName}")
            new.release()
            file.delete()
            step = Step.Failed(Why.MICROPHONE)
        }
    }

    /** Ends the recording and keeps it, in memory only. */
    fun finish(context: Context) {
        val since = (step as? Step.Recording)?.since ?: return
        val whole = stopRecorder()
        val file = file(context)
        audio = if (whole) runCatching { file.readBytes() }.getOrNull()?.takeIf { it.isNotEmpty() } else null
        file.delete()
        seconds = ((SystemClock.elapsedRealtime() - since) / 1_000).toInt().coerceIn(1, VoiceNote.MAX_SECONDS)
        step = if (audio != null) Step.Ready(seconds) else Step.Failed(Why.MICROPHONE)
    }

    /** False when it was so short that nothing was recorded. */
    private fun stopRecorder(): Boolean {
        val old = recorder ?: return false
        recorder = null
        return try { old.stop(); true } catch (_: RuntimeException) { false } finally { old.release() }
    }

    /** The recording is still here after a failed sending. */
    val canRetry: Boolean get() = audio != null

    fun send(app: String, sender: String) {
        if (step !is Step.Ready && step !is Step.Failed) return
        val bytes = audio ?: return
        val link = WatchTools.bulkLimit()
        if (!VoiceNote.fits(bytes, link)) { step = Step.Failed(Why.LINK); return }
        number = number % 255 + 1
        val note = VoiceNote(number, app, sender, seconds, bytes)
        val heard = CompletableDeferred<Int>().also { answer = it }
        WatchTools.onVoiceResult = { which, code -> if (which == note.number) heard.complete(code) }
        step = Step.Sending(0)
        scope.launch {
            val id = WatchTools.helloId
            val frames = withContext(Dispatchers.Default) {
                if (id == 0L) emptyList() else listOf(ToolFrame(WatchTools.OP_VOICE_START, id, note.start()).encode()) +
                    note.pieces(link).map { ToolFrame(WatchTools.OP_VOICE_DATA, id, it).encode() }
            }
            var sent = frames.isNotEmpty()
            for ((index, frame) in frames.withIndex()) {
                // Refused already, or the wearer gave up
                if (heard.isCompleted || answer !== heard) break
                if (!WatchTools.sendBulk(frame)) { sent = false; break }
                if (answer === heard) step = Step.Sending((index + 1) * 100 / frames.size)
            }
            val code = if (sent && answer === heard) withTimeoutOrNull(ANSWER_MS) { heard.await() } else null
            if (answer !== heard) return@launch
            answer = null
            step = when (code) {
                RESULT_READY -> Step.Sent.also { audio = null }
                RESULT_ALERTS_OFF -> Step.Failed(Why.ALERTS_OFF)
                else -> Step.Failed(Why.LINK)
            }
        }
    }

    /** Stops whatever is going on and forgets the audio. */
    fun discard(context: Context) {
        stopRecorder()
        file(context).delete()
        audio = null
        answer = null
        step = Step.Idle
    }

    /** A recording cut short by a reboot or a crash must not stay on the watch. */
    fun clean(context: Context) { if (recorder == null) file(context).delete() }

    /** The recorder needs a file. It lives here while recording and is read and deleted at the end. */
    private fun file(context: Context) = File(context.cacheDir, "voice-reply.m4a")
}
