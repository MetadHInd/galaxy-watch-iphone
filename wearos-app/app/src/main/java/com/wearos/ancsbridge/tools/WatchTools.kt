package com.wearos.ancsbridge.tools

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.Say
import com.wearos.ancsbridge.say
import android.content.Context
import android.os.BatteryManager
import android.content.IntentFilter
import android.content.Intent
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.VibrationEffect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Vibrator
import android.os.VibratorManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import com.wearos.ancsbridge.voice.ShareInbox
import com.wearos.ancsbridge.voice.Shared
import java.nio.charset.StandardCharsets
import java.security.SecureRandom

/**
 * Watch-side companion tools (protocol v1, see docs/companion-protocol.md).
 * All entry points must be called on the main thread.
 * Session state only; nothing is persisted and nothing is logged.
 */
object WatchTools {
    const val OP_HELLO = 1
    const val OP_STATE = 2
    const val OP_RESULT = 3
    const val OP_CAPTURE = 4
    const val OP_FLIP = 5
    const val OP_CANCEL = 6
    const val OP_RING = 7
    const val OP_STOP = 8
    const val OP_CONTACT = 9
    const val OP_BOOK_START = 22
    const val OP_BOOK_DATA = 23
    const val OP_ROUTE = 24
    const val OP_BOOK_NEXT = 25
    const val OP_TEMPERATURE = 26
    const val OP_INFO_ASK = 27
    const val OP_WEATHER = 28
    const val OP_AGENDA = 29
    const val OP_PRESSURE = 39
    const val OP_WEATHER_MORE = 40
    const val OP_HEADPHONES = 41
    /** A reply recorded here, for the iPhone to share: what comes, its pieces, and the answer. */
    const val OP_VOICE_START = 42
    const val OP_VOICE_DATA = 43
    const val OP_VOICE_RESULT = 44
    /** An audio or a picture from the iPhone: what comes, its pieces, and from where the watch wants more. */
    const val OP_SHARE_START = 45
    const val OP_SHARE_DATA = 46
    const val OP_SHARE_NEXT = 47
    const val OP_PHOTO_ASK = 31
    const val OP_PHOTO = 32
    const val OP_GUIDE = 33
    const val OP_GUIDE_END = 34
    const val OP_GUIDE_VIEW = 35
    const val OP_MAP_ASK = 36
    const val OP_MAP_TILE = 37
    const val OP_CHARGE = 38
    const val OP_CLEAR = 10
    /** Optional v1 camera extras; absent when the phone does not advertise CAMERA_STATE. */
    const val OP_CAMERA_STATE = 16
    const val OP_COUNTDOWN = 17
    const val OP_ZOOM = 18
    const val OP_FLASH = 19
    const val OP_VIDEO_START = 20
    const val OP_VIDEO_STOP = 21

    const val CAM_VIDEO_ARMED = 1
    const val CAM_RECORDING = 2
    const val CAM_FLASH_SUPPORTED = 4
    const val CAM_FLASH_ON = 8
    const val CAM_BUSY = 16

    const val MASK_TRUSTED = 1
    const val MASK_CAMERA_ALLOWED = 2
    const val MASK_CAMERA_READY = 4
    const val MASK_RING_ALLOWED = 8
    const val MASK_CONTACTS_ALLOWED = 16

    const val RESULT_COMPLETED = 0
    const val RESULT_DENIED = 1
    const val RESULT_UNAVAILABLE = 2
    const val RESULT_FAILED = 3
    const val RESULT_CANCELLED = 4

    const val RING_LIMIT_MS = 30_000L
    /** Long enough to follow the sound around a house. The iPhone has the same limit. */
    const val REMOTE_RING_MS = 180_000L
    const val COMMAND_TIMEOUT_MS = 20_000L
    /** Video START RESULT follows the Photos save: 60 s maximum plus save margin. */
    const val VIDEO_START_TIMEOUT_MS = 90_000L
    const val VIDEO_STOP_TIMEOUT_MS = 20_000L

    const val LABEL_CAPTURE = "Capture"
    const val LABEL_FLIP = "Flip"
    const val LABEL_CANCEL = "Cancel"
    const val LABEL_RING = "Ring phone"
    const val LABEL_ZOOM = "Zoom"
    const val LABEL_FLASH = "Flash"
    const val LABEL_VIDEO = "Video"
    const val LABEL_VIDEO_STOP = "Stop video"

    private val EXTRA_LABELS = setOf(LABEL_ZOOM, LABEL_FLASH, LABEL_VIDEO, LABEL_VIDEO_STOP)

    private const val MAX_ID = 0xFFFF_FFFFL
    private const val MAX_HELLO_ID = 1_000_000_000
    private const val MAX_CONTACT_CHUNKS = 16
    private const val MAX_CONTACT_CHUNK_BYTES = 12
    private const val MAX_CONTACTS = 16
    private const val MAX_SEEN_IDS = 64

    data class Contact(val name: String, val number: String)

    /** HELLO ID shown on both devices for trust confirmation. 0 when not connected. */
    var helloId by mutableStateOf(0L)
        private set
    var mask by mutableStateOf(0)
        private set
    var statusText by mutableStateOf(say(R.string.tools_not_connected))
        private set
    var lastResult by mutableStateOf<String?>(null)
        private set
    var ringLocal by mutableStateOf(false)
        private set
    var ringRemote by mutableStateOf(false)
        private set
    /** Camera extras are usable only after a CAMERA_STATE for the current HELLO while grant and ready hold. */
    var cameraExtrasReady by mutableStateOf(false)
        private set
    var countdownSeconds by mutableStateOf(0)
        private set
    var zoom by mutableStateOf(0)
        private set
    var maxZoom by mutableStateOf(0)
        private set
    var flashOn by mutableStateOf(false)
        private set
    var flashSupported by mutableStateOf(false)
        private set
    var isRecording by mutableStateOf(false)
        private set
    var videoArmed by mutableStateOf(false)
        private set
    var cameraBusy by mutableStateOf(false)
        private set
    val contacts = mutableStateListOf<Contact>()
    /** The iPhone's whole address book, when it shares it. Kept in memory across reconnections. */
    var addressBook by mutableStateOf(emptyList<Contact>())
        private set
    private val book = ContactBook()
    /** Outstanding watch commands awaiting RESULT: request ID -> label. */
    val outstanding = mutableStateMapOf<Long, String>()

    private val random = SecureRandom()
    private val handler = Handler(Looper.getMainLooper())
    private var sender: ((ByteArray) -> Unit)? = null
    private var appContext: Context? = null
    private var nextId = 0L
    private var awaitingState = false
    private val timeouts = HashMap<Long, Runnable>()
    /** Phone-originated IDs already handled this session (bounded). */
    private val seenPhoneIds = LinkedHashSet<Long>()
    private var ringtone: Ringtone? = null
    private val stopLocalRunnable = Runnable { stopLocal() }
    private val stopRemoteRunnable = Runnable { stopAllAlerts() }

    private var contactActive = false
    private var contactId = 0L
    private var contactTotal = 0
    private var contactNext = 0
    private val contactChunks = ArrayList<ByteArray>()

    fun allows(bit: Int): Boolean = (mask and bit) != 0

    fun canCapture(): Boolean = canUse(MASK_CAMERA_ALLOWED) && allows(MASK_CAMERA_READY)

    fun canFlip(): Boolean = canUse(MASK_CAMERA_ALLOWED)

    fun canRing(): Boolean = canUse(MASK_RING_ALLOWED) && !ringRemote

    /** Optional zoom, flash and video controls. Requires the current HELLO's CAMERA_STATE. */
    fun canExtras(): Boolean = canCapture() && cameraExtrasReady

    fun cameraOccupied(): Boolean = cameraBusy || isRecording || outstanding.values.any {
        it == LABEL_CAPTURE || it == LABEL_VIDEO || it == LABEL_VIDEO_STOP
    }

    /** Starts a session with a fresh HELLO ID and announces it to the phone. */
    fun connected(context: Context, send: (ByteArray) -> Unit) {
        appContext = context.applicationContext
        beginSession(send)
    }

    internal fun beginSession(send: (ByteArray) -> Unit) {
        resetSession()
        sender = send
        helloId = random.nextInt(MAX_HELLO_ID).toLong() + 1L
        sentTemperature = null
        sentCharge = null
        nextId = helloId
        awaitingState = true
        statusText = say(R.string.tools_waiting)
        send(ToolFrame(OP_HELLO, helloId).encode())
    }

    /** The iPhone has not answered the HELLO: it may have missed it, or its answer got lost. Until then routes and weather are dead. */
    val isWaitingForPhone: Boolean get() = sender != null && awaitingState

    /** The same HELLO again, never a new ID: the first answer may still be on its way. */
    fun helloAgain() {
        if (isWaitingForPhone) sender?.invoke(ToolFrame(OP_HELLO, helloId).encode())
    }

    /** Milliseconds to wait for an answer before the HELLO number [tries] + 2. */
    internal fun helloWait(tries: Int): Long = HELLO_WAITS_MS[tries.coerceAtMost(HELLO_WAITS_MS.lastIndex)]
    private val HELLO_WAITS_MS = longArrayOf(4_000, 8_000, 30_000, 60_000, 5 * 60_000)

    /** Clears transfers, contacts, pending commands, alerts and the HELLO ID. */
    fun disconnected() {
        resetSession()
        sender = null
        helloId = 0L
        statusText = say(R.string.disconnected)
    }

    fun receive(frame: ToolFrame) {
        if (sender == null) return
        when (frame.op) {
            // A restoration request may cross a HELLO already in flight. The
            // first STATE must still match that HELLO; never rotate its ID twice.
            126 -> sender?.let { send ->
                if (awaitingState) send(ToolFrame(OP_HELLO, helloId).encode()) else beginSession(send)
            }
            OP_STATE -> onState(frame)
            OP_RESULT -> onResult(frame)
            OP_RING -> onPhoneRing(frame.id)
            OP_STOP -> onPhoneStop(frame.id)
            OP_CONTACT -> onContactChunk(frame)
            OP_CLEAR -> onClear(frame.id)
            OP_BOOK_START, OP_BOOK_DATA -> onBook(frame)
            OP_ROUTE -> onRoute(frame)
            OP_WEATHER -> onWeather(frame)
            OP_WEATHER_MORE -> if (frame.id == helloId) weatherMore = WeatherDetails.parse(frame.payload) ?: weatherMore
            OP_PRESSURE -> if (frame.id == helloId && frame.payload.isEmpty()) measurePressure()
            OP_HEADPHONES -> if (frame.id == helloId && frame.payload.size == 1) onHeadphones?.invoke(frame.payload[0].toInt() == 1)
            OP_VOICE_RESULT -> if (frame.id == helloId) onVoiceResult?.invoke(frame.payload[0].toInt() and 0xff, frame.payload[1].toInt() and 0xff)
            OP_SHARE_START -> if (frame.id == helloId) { shareRetries = 0; onShare(shareInbox.start(frame.payload)) }
            OP_SHARE_DATA -> if (frame.id == helloId) onShare(shareInbox.add(frame.payload))
            OP_AGENDA -> onAgenda(frame)
            OP_PHOTO -> onPhoto(frame)
            OP_GUIDE -> onGuide(frame)
            OP_MAP_TILE -> onTile(frame)
            OP_GUIDE_END -> if (frame.id == helloId) dropGuide()
            OP_CAMERA_STATE -> onCameraState(frame)
            OP_COUNTDOWN -> onCountdown(frame)
        }
    }

    fun startCapture(delaySeconds: Int, count: Int): Boolean {
        if (!canCapture() || cameraOccupied()) return false
        if (delaySeconds !in intArrayOf(0, 3, 10) || count !in intArrayOf(1, 3)) return false
        return issue(LABEL_CAPTURE, OP_CAPTURE,
            byteArrayOf(delaySeconds.toByte(), count.toByte())) != null
    }

    fun startFlip(): Boolean {
        if (!canFlip() || cameraOccupied()) return false
        return issue(LABEL_FLIP, OP_FLIP) != null
    }

    /** Cancel is allowed while a capture is pending. */
    fun startCancel(): Boolean {
        if (!canFlip()) return false
        if (issue(LABEL_CANCEL, OP_CANCEL) == null) return false
        countdownSeconds = 0
        return true
    }

    /** Zoom factor in 1..maxZoom. The phone confirms through CAMERA_STATE and RESULT. */
    fun startZoom(factor: Int): Boolean {
        if (!canExtras() || cameraOccupied() || factor !in 1..maxZoom || factor !in 1..5) return false
        if (outstanding.values.any { it == LABEL_ZOOM }) return false
        return issue(LABEL_ZOOM, OP_ZOOM, byteArrayOf(factor.toByte())) != null
    }

    /** Requests flash state. Displayed flash changes only after CAMERA_STATE. */
    fun startFlash(enabled: Boolean): Boolean {
        if (!canExtras() || cameraOccupied() || !flashSupported) return false
        if (outstanding.values.any { it == LABEL_FLASH }) return false
        return issue(LABEL_FLASH, OP_FLASH, byteArrayOf(if (enabled) 1 else 0)) != null
    }

    /** Silent opt-in video. RESULT follows the Photos save; 90 s budget. */
    fun startVideo(): Boolean {
        if (!canExtras() || !videoArmed || cameraOccupied()) return false
        return issue(LABEL_VIDEO, OP_VIDEO_START, timeoutMs = VIDEO_START_TIMEOUT_MS) != null
    }

    /** Allowed while recording or while START is pending. Never infers a save from state. */
    fun stopVideo(): Boolean {
        if (!canExtras()) return false
        if (!isRecording && outstanding.values.none { it == LABEL_VIDEO }) return false
        if (outstanding.values.any { it == LABEL_VIDEO_STOP }) return false
        return issue(LABEL_VIDEO_STOP, OP_VIDEO_STOP, timeoutMs = VIDEO_STOP_TIMEOUT_MS) != null
    }

    /** Rings the phone; result tracked. Auto-stops and notifies phone after [REMOTE_RING_MS]. */
    fun startRemoteRing(): Boolean {
        if (!canRing()) return false
        if (issue(LABEL_RING, OP_RING) == null) return false
        ringRemote = true
        handler.removeCallbacks(stopRemoteRunnable)
        handler.postDelayed(stopRemoteRunnable, REMOTE_RING_MS)
        return true
    }

    /**
     * Stops local alert and any remote alert. Always notifies the phone when
     * trusted, even for a local-only alert, unless [notifyPhone] is false.
     */
    fun stopAllAlerts(notifyPhone: Boolean = true) {
        stopLocal()
        handler.removeCallbacks(stopRemoteRunnable)
        ringRemote = false
        if (notifyPhone && allows(MASK_TRUSTED)) issue(null, OP_STOP)
    }

    private fun canUse(bit: Int): Boolean = sender != null && allows(MASK_TRUSTED) && allows(bit)

    private fun onState(frame: ToolFrame) {
        if (frame.id != helloId || frame.payload.isEmpty()) return
        awaitingState = false
        mask = frame.payload[0].toInt() and 0xFF
        statusText = if (allows(MASK_TRUSTED)) say(R.string.connected) else say(R.string.tools_not_trusted)
        if (!allows(MASK_TRUSTED) || !allows(MASK_CONTACTS_ALLOWED)) {
            contacts.clear()
            clearBook()
            resetTransfer()
        }
        if (!allows(MASK_TRUSTED) || !allows(MASK_RING_ALLOWED)) {
            stopAllAlerts(notifyPhone = false)
        }
        if (!allows(MASK_TRUSTED)) {
            cancelAllTimeouts()
            outstanding.clear()
        }
        if (!canCapture()) clearCameraExtras()
        appContext?.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.let(::onBattery)
        askWeather()
    }

    // ---- Weather, altitude and calendar ----

    /** Kept across reconnections, so the last forecast is there without the iPhone. */
    var weather by mutableStateOf<WatchWeather?>(null)
        private set
    var weatherStatus by mutableStateOf<InfoStatus?>(null)
        private set
    /** They arrive right after their forecast. */
    var weatherMore by mutableStateOf<WeatherDetails?>(null)
        private set
    /** Null until the iPhone answers. In memory only and gone with the connection. */
    var agenda by mutableStateOf<List<AgendaItem>?>(null)
        private set
    var agendaStatus by mutableStateOf<InfoStatus?>(null)
        private set
    /** Told when a forecast arrives, for the tile and the watch face. */
    var onNewWeather: (() -> Unit)? = null

    fun askWeather() = askInfo(1)
    fun askAgenda() = askInfo(2)

    /** Which recorded reply, and how it went. */
    var onVoiceResult: ((Int, Int) -> Unit)? = null
    /** An audio or a picture that arrived whole. */
    internal var onShared: ((Shared) -> Unit)? = null
    private val shareInbox = ShareInbox()
    private var shareRetries = 0
    private val shareLate = Runnable {
        if (++shareRetries > SHARE_RETRIES) shareInbox.clear() else onShare(shareInbox.again())
    }

    private fun onShare(step: ShareInbox.Step) {
        val number = shareInbox.current
        when (step) {
            ShareInbox.Step.Wait -> {}
            is ShareInbox.Step.Ask -> askShare(number, step.offset)
            ShareInbox.Step.Refuse -> askShare(number.coerceAtLeast(0), ShareInbox.REFUSED)
            is ShareInbox.Step.Done -> {
                shareRetries = 0
                askShare(number, step.shared.data.size)
                onShared?.invoke(step.shared)
            }
        }
        handler.removeCallbacks(shareLate)
        // Only while something is on its way
        if (shareInbox.busy) handler.postDelayed(shareLate, SHARE_LATE_MS)
    }

    private fun askShare(number: Int, offset: Int) {
        sender?.invoke(ToolFrame(OP_SHARE_NEXT, helloId, ShareInbox.request(number, offset)).encode())
    }

    private const val SHARE_LATE_MS = 3_000L
    private const val SHARE_RETRIES = 5

    /** Writes one frame and waits until the iPhone has it. Set by the link while the tools are up. */
    var bulk: (suspend (ByteArray) -> Boolean)? = null
    /** The largest frame that goes in a single write. */
    var bulkLimit: () -> Int = { 20 }

    suspend fun sendBulk(frame: ByteArray): Boolean = bulk?.invoke(frame) == true

    /** Told whether the iPhone has headphones on, only after [askHeadphones]. */
    var onHeadphones: ((Boolean) -> Unit)? = null

    /** Asks if a call's sound belongs to headphones on the iPhone. False when nobody could answer. */
    fun askHeadphones(): Boolean {
        val send = sender ?: return false
        if (awaitingState || !allows(MASK_TRUSTED)) return false
        send(ToolFrame(OP_HEADPHONES, helloId).encode())
        return true
    }

    private fun askInfo(kind: Int) {
        if (awaitingState || helloId == 0L) return
        sender?.invoke(ToolFrame(OP_INFO_ASK, helloId, byteArrayOf(kind.toByte())).encode())
    }

    private fun onWeather(frame: ToolFrame) {
        if (frame.id != helloId) return
        val status = InfoStatus.entries.getOrNull(frame.payload[0].toInt()) ?: return
        val found = WatchWeather.parse(frame.payload)
        if (status == InfoStatus.READY && found == null) return
        weatherStatus = status
        if (found != null || status == InfoStatus.NOT_SET) weather = found
        onNewWeather?.invoke()
    }

    private fun onAgenda(frame: ToolFrame) {
        if (frame.id != helloId) return
        val status = InfoStatus.entries.getOrNull(frame.payload[0].toInt()) ?: return
        val found = AgendaItem.parse(frame.payload)
        if (status == InfoStatus.READY && found == null) return
        agendaStatus = status
        agenda = found
    }

    // ---- Guidance with the iPhone's location ----

    /** Null when no trip is running. Kept through a short loss of the link. */
    var guide by mutableStateOf<WatchGuide?>(null)
        private set
    /** Ended here: moments still on their way must not open it again. */
    private var guideEnded = false
    private var buzzer = TurnBuzz()

    private fun onGuide(frame: ToolFrame) {
        if (frame.id != helloId || !allows(MASK_TRUSTED) || guideEnded) return
        val next = WatchGuide.parse(frame.payload) ?: return
        val before = guide
        guide = next
        android.util.Log.d("WatchTools", "Guide moment, streets ${if (next.tile == null) "no" else if (next.tile.key in tiles) "shown" else "named"}")
        if (!next.arrived) fillMap()
        val context = appContext ?: return
        if (next.arrived) putWristBack(context) else restWrist(context)
        if (before == null) RouteAlert.showGuide(context, next)
        buzzer.next(next)?.let { RouteAlert.announce(context, next, it) }
    }

    private const val WRIST_MS = 3 * 60_000L
    private val wristTimeout = Runnable { appContext?.let(::putWristBack) }

    /** Each moment renews it: a trip that goes silent does not keep the wrist off. */
    private fun restWrist(context: Context) {
        handler.removeCallbacks(wristTimeout)
        handler.postDelayed(wristTimeout, WRIST_MS)
        WristWake(WristSetting(context)).rest()
    }

    /** At the end of a trip, and when the app starts, as it may have died during one. */
    fun putWristBack(context: Context) {
        handler.removeCallbacks(wristTimeout)
        WristWake(WristSetting(context)).putBack()
    }

    private fun dropGuide() {
        guide = null
        guideEnded = false
        buzzer = TurnBuzz()
        clearTiles()
        appContext?.let(RouteAlert::hide)
        appContext?.let(::putWristBack)
    }

    /** From the watch: the iPhone stops too and answers with its own end. */
    fun endGuide() {
        guide = null
        guideEnded = true
        clearTiles()
        appContext?.let(RouteAlert::hide)
        appContext?.let(::putWristBack)
        if (helloId != 0L) sender?.invoke(ToolFrame(OP_GUIDE_END, helloId).encode())
    }

    /** Ready to be drawn. The rest of the route waits in [routeMap] as it came. */
    private const val MAX_TILES = 4
    private const val FILL_PAUSE_MS = 150L
    private const val MAX_TILE_SIDE = 480
    private const val MAX_TILE_PIECES = 48
    private val tiles = mutableStateMapOf<Long, ImageBitmap>()
    private val tileOrder = ArrayDeque<Long>()
    private val routeMap = RouteMap()
    private val fill = Runnable { fillMap() }
    private val tileTimeout: Runnable = Runnable { tileLoader.skip() }
    private val tileLoader: ContactPhotos = ContactPhotos(MAX_TILE_PIECES) { key ->
        handler.removeCallbacks(tileTimeout)
        handler.postDelayed(tileTimeout, PHOTO_TIMEOUT_MS)
        if (helloId != 0L) sender?.invoke(ToolFrame(OP_MAP_ASK, helloId, ByteArray(4) { (key shr (8 * it)).toByte() }).encode())
    }

    /** The streets here, asked for only while someone looks. */
    fun tile(tile: WatchGuide.Tile): ImageBitmap? = tiles[tile.key]

    fun wantTile(tile: WatchGuide.Tile) {
        // With the next one ready too, the map never goes blank
        show(tile.key + 1)
        show(tile.key)
        if (routeMap[tile.key] == null) tileLoader.want(tile.key) else fillMap()
    }

    private fun show(key: Long) {
        if (key in tiles) return
        val bytes = routeMap[key] ?: return
        val image = decode(bytes, MAX_TILE_SIDE)
        if (image == null) {
            routeMap.remove(key)
            tileLoader.forget(key)
            return
        }
        tiles[key] = image
        tileOrder.addLast(key)
        if (tileOrder.size > MAX_TILES) tiles.remove(tileOrder.removeFirst())
    }

    /** The whole route, one square at a time: afterwards the map needs no radio. */
    private fun fillMap() {
        val here = guide?.takeIf { !it.arrived }?.tile ?: return
        if (helloId == 0L || tileLoader.current != null) return
        routeMap.missing(here.key, SystemClock.elapsedRealtime())?.let(tileLoader::want)
    }

    private fun onTile(frame: ToolFrame) {
        if (frame.id != helloId || !allows(MASK_TRUSTED) || guide == null) return
        val got = tileLoader.piece(frame.payload)
        android.util.Log.d("WatchTools", if (got == null) "Streets piece" else "Streets complete, empty=${got.image == null}")
        if (tileLoader.current == null) handler.removeCallbacks(tileTimeout)
        if (got == null) return
        val image = got.image
        if (image == null) {
            // Not drawn yet: it can be asked again
            tileLoader.forget(got.key)
            routeMap.absent(got.key, SystemClock.elapsedRealtime())
            return
        }
        routeMap.keep(got.key, image).forEach(tileLoader::forget)
        guide?.tile?.key?.let { if (got.key == it || got.key == it + 1) show(got.key) }
        // A breath between two, for the other messages of the link
        handler.removeCallbacks(fill)
        handler.postDelayed(fill, FILL_PAUSE_MS)
    }

    private fun clearTiles() {
        handler.removeCallbacks(tileTimeout)
        handler.removeCallbacks(fill)
        tileLoader.clear()
        routeMap.clear()
        tiles.clear()
        tileOrder.clear()
    }

    /** Null for anything that is not a small picture. */
    private fun decode(bytes: ByteArray, side: Int): ImageBitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outWidth !in 1..side || options.outHeight !in 1..side) return null
        options.inJustDecodeBounds = false
        options.inPreferredConfig = Bitmap.Config.RGB_565
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
    }

    /** Tells the iPhone whether the route is on the screen, so that it only speaks when it matters. */
    fun guideInView(shown: Boolean, look: MapLook = MapLook()) {
        if (helloId != 0L && guide != null) sender?.invoke(ToolFrame(OP_GUIDE_VIEW, helloId, if (shown) look.payload() else byteArrayOf(0)).encode())
    }

    // ---- Contact photos ----

    private const val PHOTO_TIMEOUT_MS = 6_000L
    private const val MAX_PHOTOS = 200
    private const val MAX_PHOTO_SIDE = 256
    private val images = mutableStateMapOf<Long, ImageBitmap>()
    /** Oldest first, to make room. */
    private val imageOrder = ArrayDeque<Long>()
    private val photoTimeout: Runnable = Runnable { photos.skip() }
    private val photos: ContactPhotos = ContactPhotos { key ->
        val send = sender
        handler.removeCallbacks(photoTimeout)
        handler.postDelayed(photoTimeout, PHOTO_TIMEOUT_MS)
        if (send != null && helloId != 0L) {
            send(ToolFrame(OP_PHOTO_ASK, helloId, ByteArray(4) { (key shr (8 * it)).toByte() }).encode())
        }
    }

    fun photo(contact: Contact): ImageBitmap? = images[ContactPhotos.key(contact)]

    fun wantPhoto(contact: Contact) {
        if (canUse(MASK_CONTACTS_ALLOWED)) photos.want(ContactPhotos.key(contact))
    }

    private fun onPhoto(frame: ToolFrame) {
        if (frame.id != helloId || !allows(MASK_TRUSTED) || !allows(MASK_CONTACTS_ALLOWED)) return
        val photo = photos.piece(frame.payload)
        if (photos.current == null) handler.removeCallbacks(photoTimeout)
        images[photo?.key ?: return] = decode(photo.image ?: return, MAX_PHOTO_SIDE) ?: return
        imageOrder.remove(photo.key)
        imageOrder.addLast(photo.key)
        if (imageOrder.size > MAX_PHOTOS) imageOrder.removeFirst().let { images.remove(it); photos.forget(it) }
    }

    private val pressures = PressureLog()
    private var measuring = false
    private var triedPressure: Long? = null
    /** hPa in three hours, once there are enough readings. */
    var pressureChange by mutableStateOf<Double?>(null)
        private set

    /** One short reading, for the trend and for the iPhone's forecast. */
    private fun measurePressure() {
        val context = appContext ?: return
        if (measuring) return
        measuring = true
        lastSent = null
        handler.postDelayed({ measuring = false }, 5_000)
        Barometer(context).once(context, ::onPressure)
    }

    fun onPressure(hectopascals: Double) {
        pressures.add(SystemClock.elapsedRealtime(), hectopascals)
        pressureChange = pressures.change()
        if (awaitingState || helloId == 0L) return
        // Each look at the home screen measures: the radio is only for what moved, about two metres
        val now = SystemClock.elapsedRealtime()
        if (lastSent?.let { it.session == helloId && now - it.at < PressureLog.EVERY_MS && kotlin.math.abs(it.pressure - hectopascals) < 0.2 } == true) return
        lastSent = SentPressure(helloId, now, hectopascals)
        pressures.payload()?.let { sender?.invoke(ToolFrame(OP_PRESSURE, helloId, it).encode()) }
    }

    private data class SentPressure(val session: Long, val at: Long, val pressure: Double)
    /** Forgotten when the iPhone asks for a reading. */
    private var lastSent: SentPressure? = null

    private var sentTemperature: Int? = null

    private var sentCharge: ChargeState? = null

    /** On the charger or not, and the minutes to 100 % that Android works out. */
    private fun sendCharge(intent: Intent) {
        val send = sender ?: return
        if (awaitingState || helloId == 0L) return
        val left = appContext?.getSystemService(BatteryManager::class.java)?.computeChargeTimeRemaining() ?: -1L
        val now = ChargeState.of(intent.getIntExtra(BatteryManager.EXTRA_STATUS, 0), left)
        if (!now.isNews(sentCharge)) return
        sentCharge = now
        send(ToolFrame(OP_CHARGE, helloId, now.payload()).encode())
    }

    /** The battery's own sensor, in tenths of a degree. Sent when it moves one degree. */
    fun onBattery(intent: Intent) {
        sendCharge(intent)
        // The watch is awake already: a reading each half hour wakes nothing up
        val now = SystemClock.elapsedRealtime()
        // Counted from the try: a sensor that does not answer is not asked again and again
        if (pressures.isDue(now) && (triedPressure?.let { now - it >= PressureLog.EVERY_MS } ?: true)) {
            triedPressure = now
            measurePressure()
        }
        val tenths = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
        if (tenths !in -400..1000 || awaitingState || helloId == 0L) return
        if (sentTemperature?.let { kotlin.math.abs(it - tenths) < 10 } == true) return
        val send = sender ?: return
        sentTemperature = tenths
        send(ToolFrame(OP_TEMPERATURE, helloId, byteArrayOf(tenths.toByte(), (tenths shr 8).toByte())).encode())
    }

    /** CAMERA_STATE is bound to the current HELLO; stale or untrusted frames are ignored. */
    private fun onCameraState(frame: ToolFrame) {
        if (frame.id != helloId || frame.payload.size != 3) return
        if (!canCapture()) {
            clearCameraExtras()
            return
        }
        val flags = frame.payload[0].toInt() and 0xFF
        if (flags > 31 || frame.payload[1].toInt() !in 1..5 || frame.payload[2].toInt() !in 1..frame.payload[1].toInt()) return
        maxZoom = frame.payload[1].toInt() and 0xFF
        zoom = frame.payload[2].toInt() and 0xFF
        videoArmed = (flags and CAM_VIDEO_ARMED) != 0
        isRecording = (flags and CAM_RECORDING) != 0
        flashSupported = (flags and CAM_FLASH_SUPPORTED) != 0
        flashOn = (flags and CAM_FLASH_ON) != 0
        cameraBusy = (flags and CAM_BUSY) != 0
        cameraExtrasReady = true
    }

    /** Countdown is tied to the photo request, never the session HELLO. */
    private fun onCountdown(frame: ToolFrame) {
        if (!canExtras() || outstanding[frame.id] != LABEL_CAPTURE || outstanding.containsValue(LABEL_CANCEL)) return
        val seconds = frame.payload.singleOrNull()?.toInt() ?: return
        if (seconds in 0..10) countdownSeconds = seconds
    }

    /** Closing the preview can race a submitted Photos save. Keep waiting for
     * its exact result while the same trusted grant and session still exist. */
    private fun clearCameraExtras() {
        cameraExtrasReady = false
        countdownSeconds = 0
        zoom = 0
        maxZoom = 0
        flashOn = false
        flashSupported = false
        isRecording = false
        videoArmed = false
        cameraBusy = false
        val retainVideo = canUse(MASK_CAMERA_ALLOWED)
        outstanding.filterValues {
            it in EXTRA_LABELS && !(retainVideo && (it == LABEL_VIDEO || it == LABEL_VIDEO_STOP))
        }.keys.toList().forEach { id ->
            cancelTimeout(id)
            outstanding.remove(id)
        }
    }

    /** RESULT: frame.id is the original watch request ID; payload is one status byte. */
    private fun onResult(frame: ToolFrame) {
        if (frame.payload.isEmpty()) return
        val code = frame.payload[0].toInt() and 0xFF
        val label = outstanding.remove(frame.id) ?: return
        cancelTimeout(frame.id)
        if (label == LABEL_CAPTURE) countdownSeconds = 0
        if (label == LABEL_RING && code != RESULT_COMPLETED) {
            ringRemote = false
            handler.removeCallbacks(stopRemoteRunnable)
        }
        if (label == LABEL_CAPTURE && code == RESULT_COMPLETED) vibrateSuccess()
        lastResult = if (code == RESULT_COMPLETED && (label == LABEL_VIDEO || label == LABEL_VIDEO_STOP)) {
            say(R.string.tools_video_saved)
        } else "${Say.shown(label)}: ${resultText(code)}"
    }

    private fun onPhoneRing(id: Long) {
        if (!acceptPhoneId(id)) return
        val code = when {
            !allows(MASK_TRUSTED) || !allows(MASK_RING_ALLOWED) -> RESULT_DENIED
            startLocal() -> RESULT_COMPLETED
            else -> RESULT_UNAVAILABLE
        }
        sendResult(id, code)
    }

    private fun onRoute(frame: ToolFrame) {
        if (!acceptPhoneId(frame.id)) return
        val context = appContext
        val route = Route.parse(frame.payload)
        sendResult(frame.id, when {
            !allows(MASK_TRUSTED) -> RESULT_DENIED
            context != null && route != null && RouteAlert.show(context, route) -> RESULT_COMPLETED
            else -> RESULT_UNAVAILABLE
        })
    }

    private fun onPhoneStop(id: Long) {
        if (!acceptPhoneId(id)) return
        stopLocal()
        handler.removeCallbacks(stopRemoteRunnable)
        ringRemote = false
        sendResult(id, RESULT_COMPLETED)
    }

    private fun onClear(id: Long) {
        if (!acceptPhoneId(id)) return
        contacts.clear()
        clearBook()
        resetTransfer()
        sendResult(id, RESULT_COMPLETED)
    }

    private fun clearBook() {
        book.clear()
        photos.clear()
        images.clear()
        imageOrder.clear()
        addressBook = emptyList()
    }

    /** The answer to START tells the iPhone whether to send the data: UNAVAILABLE means "not here yet". */
    private fun onBook(frame: ToolFrame) {
        if (!allows(MASK_TRUSTED) || !allows(MASK_CONTACTS_ALLOWED)) {
            clearBook()
            if (frame.op == OP_BOOK_START) sendResult(frame.id, RESULT_DENIED)
            return
        }
        val step = if (frame.op == OP_BOOK_START) book.start(frame.id, frame.payload) else book.data(frame.id, frame.payload)
        when (step) {
            ContactBook.Step.SEND_IT -> sendResult(frame.id, RESULT_UNAVAILABLE)
            ContactBook.Step.HAVE_IT, ContactBook.Step.DONE -> {
                // A photo may have changed with the book: the old one stays until the new one comes
                if (step == ContactBook.Step.DONE) photos.clear()
                addressBook = book.entries
                sendResult(frame.id, RESULT_COMPLETED)
            }
            ContactBook.Step.NEXT -> sender?.invoke(ToolFrame(OP_BOOK_NEXT, frame.id,
                byteArrayOf(book.nextPiece.toByte(), (book.nextPiece shr 8).toByte())).encode())
            ContactBook.Step.REJECTED -> sendResult(frame.id, RESULT_FAILED)
            ContactBook.Step.MORE, ContactBook.Step.IGNORED -> Unit
        }
    }

    private fun onContactChunk(frame: ToolFrame) {
        val id = frame.id
        if (seenPhoneIds.contains(id)) return
        val p = frame.payload
        if (p.size < 3) return
        if (!allows(MASK_TRUSTED) || !allows(MASK_CONTACTS_ALLOWED)) {
            resetTransfer()
            if (acceptPhoneId(id)) sendResult(id, RESULT_DENIED)
            return
        }
        val index = p[0].toInt() and 0xFF
        val total = p[1].toInt() and 0xFF
        val chunk = p.copyOfRange(2, p.size)
        // Stray chunk from another transfer while one is active: ignore, keep active transfer.
        if (contactActive && id != contactId && index != 0) return
        if (total !in 1..MAX_CONTACT_CHUNKS || index >= total ||
            chunk.size !in 1..MAX_CONTACT_CHUNK_BYTES) {
            failTransfer(id)
            return
        }
        if (index == 0) {
            resetTransfer()
            contactActive = true
            contactId = id
            contactTotal = total
        } else if (id != contactId || total != contactTotal || index != contactNext) {
            failTransfer(id)
            return
        }
        contactChunks.add(chunk)
        contactNext++
        if (contactNext == contactTotal) {
            val decoded = decodeContact(contactChunks)
            resetTransfer()
            acceptPhoneId(id)
            when {
                decoded == null -> sendResult(id, RESULT_FAILED)
                decoded in contacts -> sendResult(id, RESULT_COMPLETED)
                contacts.size >= MAX_CONTACTS -> sendResult(id, RESULT_FAILED)
                else -> {
                    contacts.add(decoded)
                    sendResult(id, RESULT_COMPLETED)
                }
            }
        }
    }

    /** Marks an ID handled. Returns false when it was already seen. Bounded set. */
    private fun acceptPhoneId(id: Long): Boolean {
        if (seenPhoneIds.contains(id)) return false
        if (seenPhoneIds.size >= MAX_SEEN_IDS) seenPhoneIds.remove(seenPhoneIds.first())
        seenPhoneIds.add(id)
        return true
    }

    private fun failTransfer(id: Long) {
        val active = contactActive && contactId == id
        resetTransfer()
        if (active && acceptPhoneId(id)) sendResult(id, RESULT_FAILED)
    }

    private fun sendResult(id: Long, code: Int) {
        sender?.invoke(ToolFrame(OP_RESULT, id, byteArrayOf(code.toByte())).encode())
    }

    /** Sends a watch command with the next request ID; tracks it when labelled. */
    private fun issue(
        label: String?,
        op: Int,
        payload: ByteArray = byteArrayOf(),
        timeoutMs: Long = COMMAND_TIMEOUT_MS
    ): Long? {
        val send = sender ?: return null
        val id = nextCommandId()
        if (label != null) {
            outstanding[id] = label
            val timeout = Runnable {
                timeouts.remove(id)
                if (label == LABEL_CAPTURE) countdownSeconds = 0
                if (outstanding.remove(id) != null) lastResult = say(R.string.tools_no_confirmation, Say.shown(label))
            }
            timeouts[id] = timeout
            handler.postDelayed(timeout, timeoutMs)
        }
        send(ToolFrame(op, id, payload).encode())
        return id
    }

    private fun nextCommandId(): Long {
        nextId = if (nextId <= 0L || nextId >= MAX_ID) 1L else nextId + 1L
        return nextId
    }

    private fun cancelTimeout(id: Long) {
        timeouts.remove(id)?.let { handler.removeCallbacks(it) }
    }

    private fun cancelAllTimeouts() {
        timeouts.values.forEach { handler.removeCallbacks(it) }
        timeouts.clear()
    }

    /** Starts looping ringtone and repeating vibration. Stops at 30 seconds. */
    private fun startLocal(): Boolean {
        stopLocal()
        val ctx = appContext ?: return false
        val tone = RingtoneManager.getRingtone(
            ctx, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        ) ?: return false
        tone.isLooping = true
        tone.play()
        ringtone = tone
        vibrator()?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 600, 400), 0))
        ringLocal = true
        handler.removeCallbacks(stopLocalRunnable)
        handler.postDelayed(stopLocalRunnable, RING_LIMIT_MS)
        return true
    }

    private fun stopLocal() {
        handler.removeCallbacks(stopLocalRunnable)
        ringtone?.stop()
        ringtone = null
        if (ringLocal) vibrator()?.cancel()
        ringLocal = false
    }

    private fun vibrateSuccess() {
        vibrator()?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 40, 60, 40), -1))
    }

    private fun vibrator(): Vibrator? {
        val ctx = appContext ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ctx.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            ctx.getSystemService(Vibrator::class.java)
        }
    }

    private fun resetTransfer() {
        contactActive = false
        contactId = 0L
        contactTotal = 0
        contactNext = 0
        contactChunks.clear()
    }

    private fun resetSession() {
        shareInbox.clear()
        handler.removeCallbacks(shareLate)
        cancelAllTimeouts()
        outstanding.clear()
        seenPhoneIds.clear()
        resetTransfer()
        book.cancelTransfer()
        contacts.clear()
        agenda = null
        agendaStatus = null
        handler.removeCallbacks(photoTimeout)
        photos.pause()
        handler.removeCallbacks(tileTimeout)
        tileLoader.pause()
        mask = 0
        lastResult = null
        stopLocal()
        handler.removeCallbacks(stopRemoteRunnable)
        ringRemote = false
        clearCameraExtras()
    }

    private fun decodeContact(chunks: List<ByteArray>): Contact? {
        var size = 0
        for (c in chunks) size += c.size
        val all = ByteArray(size)
        var pos = 0
        for (c in chunks) {
            c.copyInto(all, pos)
            pos += c.size
        }
        val nul = indexOfNul(all, 0)
        if (nul <= 0 || indexOfNul(all, nul + 1) >= 0) return null
        val name = decodeUtf8(all, 0, nul) ?: return null
        val number = decodeUtf8(all, nul + 1, all.size) ?: return null
        if (number.isEmpty()) return null
        return Contact(name, number)
    }

    private fun indexOfNul(bytes: ByteArray, from: Int): Int {
        for (i in from until bytes.size) {
            if (bytes[i] == 0.toByte()) return i
        }
        return -1
    }

    private fun decodeUtf8(bytes: ByteArray, from: Int, to: Int): String? = try {
        StandardCharsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes, from, to - from))
            .toString()
    } catch (_: CharacterCodingException) {
        null
    }

    private fun resultText(code: Int): String = when (code) {
        RESULT_COMPLETED -> "done"
        RESULT_DENIED -> "denied"
        RESULT_UNAVAILABLE -> "unavailable"
        RESULT_FAILED -> "failed"
        RESULT_CANCELLED -> "cancelled"
        else -> "unknown"
    }
}
