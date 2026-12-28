package com.wearos.ancsbridge.ancs

import com.wearos.ancsbridge.say
import com.wearos.ancsbridge.voice.Shared
import com.wearos.ancsbridge.voice.SharedPlayer
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.IBinder
import android.os.SystemClock
import android.os.Vibrator
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.wearos.ancsbridge.ams.AmsMediaSession
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import com.wearos.ancsbridge.AncsApplication
import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.ble.AncsAdvertiser
import com.wearos.ancsbridge.ble.AncsConstants
import com.wearos.ancsbridge.calls.CallAnswering
import com.wearos.ancsbridge.calls.CallAudio
import com.wearos.ancsbridge.calls.HandsFreeChannel
import com.wearos.ancsbridge.calls.HandsFreePhone
import com.wearos.ancsbridge.ble.BleConnectionManager
import com.wearos.ancsbridge.ble.BleScanner
import com.wearos.ancsbridge.ble.BondStateReceiver
import com.wearos.ancsbridge.ble.ReconnectMode
import com.wearos.ancsbridge.health.HealthConnectReader
import com.wearos.ancsbridge.health.HealthDao
import com.wearos.ancsbridge.health.RemoteTriggerManager
import com.wearos.ancsbridge.health.HealthDatabase
import com.wearos.ancsbridge.health.HealthServicesCollector
import com.wearos.ancsbridge.health.HealthSyncManager
import com.wearos.ancsbridge.tools.WatchTools
import com.wearos.ancsbridge.model.AncsEvent
import com.wearos.ancsbridge.model.AncsNotification
import com.wearos.ancsbridge.model.ConnectionState
import com.wearos.ancsbridge.ui.ActiveCallActivity
import com.wearos.ancsbridge.ui.IncomingCallActivity
import com.wearos.ancsbridge.ui.MainActivity
import com.wearos.ancsbridge.tools.ToolsPages
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Foreground service that manages the BLE connection to iPhone and ANCS notification pipeline.
 *
 * Pipeline: BLE scan → connect → bond → subscribe → receive NS events →
 *           fetch attributes via CP → parse DS response → post Android notification
 */
@SuppressLint("MissingPermission")
class AncsService : Service() {

    companion object {
        private const val TAG = "AncsService"
        private const val SERVICE_NOTIFICATION_ID = 1
        private const val NOTIFICATION_ID_BASE = 1000

        const val ACTION_START = "com.wearos.ancsbridge.START"
        const val ACTION_STOP = "com.wearos.ancsbridge.STOP"
        const val ACTION_CONNECT = "com.wearos.ancsbridge.CONNECT"
        const val ACTION_DISCONNECT = "com.wearos.ancsbridge.DISCONNECT"
        const val ACTION_RECONNECT = "com.wearos.ancsbridge.RECONNECT"
        const val ACTION_PERFORM_NOTIFICATION_ACTION = "com.wearos.ancsbridge.PERFORM_ACTION"
        const val ACTION_SEND_MESSAGE_REPLY = "com.wearos.ancsbridge.MESSAGE_REPLY"
        const val ACTION_SEND_QUICK_REPLY = "com.wearos.ancsbridge.QUICK_REPLY"
        const val ACTION_CLEAR_ALL = "com.wearos.ancsbridge.CLEAR_ALL"
        const val EXTRA_DEVICE_ADDRESS = "device_address"
        const val EXTRA_ACTION_ID = "action_id"
        private const val EXTRA_UIDS = "wearbridge.uids"
        const val EXTRA_QUICK_REPLY_TEXT = "quick_reply_text"
        const val NOTIFICATION_ID_CALL = 999

        /**
         * The call on screen, in memory. The call screen reads it once it can receive updates:
         * a name or an end that arrived while it was opening would be lost otherwise.
         */
        @Volatile var currentCall: CurrentCall? = null
            private set

        class CurrentCall(val uid: Long, val caller: String)

        private const val MAX_ACTIVE_NOTIFICATIONS = 20 // Android limit is 25; keep headroom
        private const val GROUP_SUMMARY_ID = 998
        private const val PHONE_LEFT_ID = 997
        private const val SHARED_ID = 2_000_077
        private const val ACTION_PHONE_LEFT = "com.wearos.ancsbridge.PHONE_LEFT"
        private var localDismiss: ((Int) -> Unit)? = null
        fun onLocalDismiss(card: Int) { localDismiss?.invoke(card) }

        private var chatOf: ((Int) -> ChatPage?)? = null
        /** Puts a chat on its own screen and takes its card off. Also for a card older than this service. */
        internal fun openChat(manager: NotificationManager, card: Int) {
            ChatPage.show(chatOf?.invoke(card) ?: shownChat(manager, card))
            manager.cancel(card)
            localDismiss?.invoke(card)
        }

        internal fun closeChat(turn: Int, read: Boolean) {
            val card = ChatPage.close(turn) ?: return
            if (read) readChat?.invoke(card)
        }
        private var readChat: ((Int) -> Unit)? = null

        private fun shownChat(manager: NotificationManager, card: Int): ChatPage? {
            val shown = manager.activeNotifications.firstOrNull { it.id == card && it.tag == null }?.notification ?: return null
            val style = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(shown) ?: return null
            val name = shown.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
            val lines = style.messages.mapNotNull { line ->
                line.text?.let { Conversations.Message(null, line.person?.name?.toString().orEmpty(), it.toString(), line.timestamp) }
            }
            return ChatPage(card, shown.extras.getString("wearbridge.app").orEmpty(), name, style.isGroupConversation, name, lines)
        }
        private fun notificationIdForUid(uid: Long): Int = (NOTIFICATION_ID_BASE + (uid % 500_000)).toInt()

        /** Remove prior previews locally, even when the posting service has restarted. */
        fun clearPreviews(manager: NotificationManager, appId: String? = null) {
            if (appId == null || ChatPage.open?.app == appId) ChatPage.open = null
            for (card in manager.activeNotifications) {
                val notification = card.notification
                if (notification.category == Notification.CATEGORY_CALL ||
                    notification.category == Notification.CATEGORY_MISSED_CALL) continue
                if (appId != null && notification.extras.getString("wearbridge.app") != appId) continue
                if (card.id == GROUP_SUMMARY_ID && card.tag?.startsWith("ancs_app_") == true) {
                    manager.cancel(card.tag, card.id)
                } else if (card.tag == null && card.id >= NOTIFICATION_ID_BASE &&
                    notification.group?.startsWith("ancs_") == true) {
                    manager.cancel(card.id)
                    localDismiss?.invoke(card.id)
                }
            }
        }

        // ReconnectMode.ADVERTISE: some watches restart Bluetooth without a STATE_CHANGED
        // broadcast (OnePlus Watch 2's co-processor handover), silently dropping the
        // advertising set, so restart it on this cadence while waiting for the iPhone
        private const val ADVERTISE_REFRESH_MS = 60_000L
        /** The iPhone takes up to six seconds to open the call channel, and it rings for much longer. */
        private const val ANSWER_WAIT_MS = 7_000L
        private const val ADVERTISE_RETRY_MS = 15_000L

        /** Shared connection state observable by the ViewModel */
        private val _sharedConnectionState = MutableStateFlow<ConnectionState>(ConnectionState.Idle)
        val sharedConnectionState: StateFlow<ConnectionState> = _sharedConnectionState.asStateFlow()
        private val _healthMtuBlocked = MutableStateFlow(false)
        val healthMtuBlocked = _healthMtuBlocked.asStateFlow()
        private val _healthControlReady = MutableStateFlow(false)
        /** True while the B5 health control subscription is live (negotiation may proceed). */
        val healthControlReady: StateFlow<Boolean> = _healthControlReady.asStateFlow()
        @Volatile private var healthSyncRequester: (() -> Boolean)? = null

        /** Sync Now: false when no live health session exists. Main-thread only. */
        fun requestHealthSync(): Boolean = healthSyncRequester?.invoke() ?: false
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var connectionManager: BleConnectionManager
    private lateinit var scanner: BleScanner
    private lateinit var advertiser: AncsAdvertiser
    private var advertiseJob: Job? = null
    private lateinit var notificationManager: NotificationManager
    private lateinit var vibrator: Vibrator
    private lateinit var amsMediaSession: AmsMediaSession
    private lateinit var healthDao: HealthDao
    private lateinit var healthSyncManager: HealthSyncManager
    private lateinit var healthCollector: HealthServicesCollector
    private lateinit var healthConnectReader: HealthConnectReader
    private lateinit var remoteTriggerManager: RemoteTriggerManager

    private val attributeFetcher = AttributeFetcher(DataSourceAssembler()) { connectionManager.writeControlPoint(it) }
    private val appNameCache = mutableMapOf<String, String>()
    private val redeliveryFilter = RedeliveryFilter()

    // Track active notification IDs in posting order (oldest first) for auto-cleanup
    private val activeNotificationIds = AlertIndex(MAX_ACTIVE_NOTIFICATIONS)
    private val conversations = Conversations()
    private val removals = Removals()
    private val chatPace = ChatPace()
    private val phoneLeft = PhoneLeft()
    private val pendingActions = mutableSetOf<Long>()

    // Vibration cooldown — don't vibrate more than once every 3 seconds

    // Reconnection grace period — suppress vibration for notifications arriving
    // in the first 10 seconds after subscribing (they're backlog, not truly new)
    private var subscriptionTime = 0L
    private var activeCallUid: Long = -1
        set(value) {
            field = value
            if (value == -1L) currentCall = null
        }
    // ANCS uid of the "call in progress" notification, shown as an ongoing activity
    private var ongoingCallUid: Long = -1
    private val handsFree by lazy { HandsFreePhone(applicationContext) }
    private val callAnswering by lazy { CallAnswering(handsFree) }
    private val callAudio = CallAudio(WatchTools::askHeadphones)
    private var activeCallerName = ""
    private var callOnWatch = false
    private val reconnectionGracePeriodMs = 10_000L

    // Serial queue for Control Point requests
    private val attributeRequestQueue = Channel<AttributeRequest>(Channel.BUFFERED)
    private var requestProcessorJob: Job? = null

    private data class AttributeRequest(
        val event: AncsEvent,
        val requestedAttributes: List<Int>
    )

    override fun onCreate() {
        super.onCreate()
        connectionManager = BleConnectionManager(this)
        scanner = BleScanner(this)
        advertiser = AncsAdvertiser(this)
        notificationManager = getSystemService(NotificationManager::class.java)
        vibrator = getSystemService(Vibrator::class.java)
        NotificationSettingsStore.init(this)
        localDismiss = ::forgetCard
        readChat = ::cancelCard
        chatOf = { card -> conversations[card]?.let { ChatPage(card, it.app, it.name, it.isGroup, it.latest.title, it.messages.toList()) } }

        // Register bond state receiver
        registerReceiver(connectionManager.bondStateReceiver, BondStateReceiver.intentFilter)
        // Reset on Bluetooth off, reconnect as soon as it comes back on
        registerReceiver(bluetoothStateReceiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        ContextCompat.registerReceiver(this, phoneLeftReceiver, IntentFilter(ACTION_PHONE_LEFT), ContextCompat.RECEIVER_NOT_EXPORTED)

        // Register PhoneAccount for Telecom framework integration
        // This lets us show incoming calls via the system call UI
        AncsConnectionService.registerPhoneAccount(this)

        startForeground(SERVICE_NOTIFICATION_ID, buildServiceNotification(say(R.string.service_starting)))

        // Listen for Notification Source events
        scope.launch {
            connectionManager.notificationSourceEvents.collect { data ->
                handleNotificationSourceEvent(data)
            }
        }

        // Listen for Data Source events
        scope.launch {
            connectionManager.dataSourceEvents.collect { data ->
                handleDataSourceEvent(data)
            }
        }

        // Listen for companion app call state events (Live Call Status feature)
        scope.launch {
            connectionManager.callStateEvents.collect { data ->
                handleCompanionCallState(data)
            }
        }

        // Health bridge: Room buffer, BLE sync to iPhone, and the two collectors
        // (passive Health Services for HR/steps/battery; Health Connect for
        // sleep/workouts — see specs/health-ble-protocol.md)
        val db = HealthDatabase.get(this)
        healthDao = db.healthDao()
        // The tile and the watch face ask for the weather whenever they are drawn. Drawing them
        // again for the same forecast would ask again, without end.
        var drawnWeather = WatchTools.weather
        if (WatchTools.guide == null) WatchTools.putWristBack(this)
        WatchTools.onShared = ::showShared
        WatchTools.onHeadphones = {
            if (callAudio.heard(it)) HandsFreeChannel.leave()
            // Taken off while it rings: now it belongs here
            else if (activeCallUid != -1L && !callAudio.staysOnPhone && handsFree.allowed()) HandsFreeChannel.want(this)
        }
        WatchTools.onNewWeather = {
            if (WatchTools.weather != drawnWeather) {
                drawnWeather = WatchTools.weather
                ToolsPages.refreshWeather(this)
            }
        }
        healthSyncManager = HealthSyncManager(this, healthDao, connectionManager, scope) {
            _healthMtuBlocked.value = it
        }
        healthSyncManager.onPhoneAsks = ::sendHealthNow
        healthSyncManager.start()
        healthSyncRequester = { healthSyncManager.requestSync().also { if (it) sendHealthNow() } }
        healthCollector = HealthServicesCollector(this, healthDao, scope, { scope.launch { healthSyncManager.sendNow() } }) {
            healthSyncManager.onRecordsAvailable()
        }
        healthCollector.start()
        scope.launch {
            connectionManager.healthControlReady.collect {
                _healthControlReady.value = it
                // The new link already sends again what was never confirmed
                if (it) healthCollector.reportBattery { scope.launch { healthSyncManager.sendNow() } }
            }
        }
        // Only the screens of this app collect the shared state, and only while visible
        scope.launch {
            _sharedConnectionState.subscriptionCount.map { it > 0 }.distinctUntilChanged()
                .collect { visible -> if (visible) sendHealthNow() }
        }
        healthConnectReader = HealthConnectReader(this, healthDao, db.seenHcDao(), scope) {
            healthSyncManager.onRecordsAvailable()
        }
        healthConnectReader.start()

        // Remote triggers: iPhone pushes the trigger list, watch executes by index (protocol §Remote triggers)
        remoteTriggerManager = RemoteTriggerManager(this, connectionManager, scope)
        remoteTriggerManager.start()

        // Update service notification and shared state based on connection state
        scope.launch {
            connectionManager.connectionState.collectLatest { state ->
                // Publish to shared flow so ViewModel can observe
                val previous = _sharedConnectionState.value
                _sharedConnectionState.value = state
                watchTheLink(state is ConnectionState.Connected)
                if (ToolsPages.linkLabel(previous) != ToolsPages.linkLabel(state)) {
                    ToolsPages.refreshStatus(this@AncsService, battery = false)
                }
                // Notification history is session-only: drop it when the link goes down
                if (state is ConnectionState.Disconnected || state is ConnectionState.Error) {
                    NotificationSettingsStore.setHistoryEnabled(false)
                }

                val text = when (state) {
                    is ConnectionState.Idle -> say(R.string.link_idle)
                    is ConnectionState.Scanning -> say(R.string.service_scanning)
                    is ConnectionState.Connecting -> say(R.string.service_connecting, state.deviceName ?: "iPhone")
                    is ConnectionState.Bonding -> say(R.string.service_pairing, state.deviceName ?: "iPhone")
                    is ConnectionState.Connected -> {
                        subscriptionTime = System.currentTimeMillis()
                        say(R.string.service_connected, state.deviceName ?: "iPhone")
                    }
                    is ConnectionState.Disconnected -> say(R.string.disconnected)
                    is ConnectionState.Error -> say(R.string.service_error, state.message)
                }
                // The response being waited for will never come: don't hold up the queue
                if (state is ConnectionState.Idle || state is ConnectionState.Disconnected ||
                    state is ConnectionState.Error
                ) {
                    attributeFetcher.onLinkLost()
                }
                // The link dropped while a call was ringing: its REMOVED will never come.
                if (state !is ConnectionState.Connected && state !is ConnectionState.Connecting &&
                    activeCallUid != -1L
                ) {
                    Log.i(TAG, "Link lost during a call; dismissing the call screen")
                    endActiveCall()
                }
                // Its REMOVED will never come either, and the notification is not
                // dismissable by hand.
                if (state !is ConnectionState.Connected && state !is ConnectionState.Connecting &&
                    ongoingCallUid != -1L
                ) {
                    Log.i(TAG, "Link lost during a call in progress; removing its ongoing activity")
                    notificationManager.cancel(notificationIdForUid(ongoingCallUid))
                    clearOngoingCall()
                }
                notificationManager.notify(SERVICE_NOTIFICATION_ID, buildServiceNotification(text))

                // ReconnectMode.ADVERTISE: advertise while the link is down so the iPhone can
                // come back. Not on Idle: it's also the initial value, which can arrive after
                // onStartCommand started advertising; user Disconnect stops it explicitly.
                when (state) {
                    is ConnectionState.Connected -> stopAdvertising()
                    is ConnectionState.Disconnected, is ConnectionState.Error -> startAdvertisingForBondedIPhone()
                    else -> Unit
                }
            }
        }

        // Mirror the iPhone's playback (AMS) as a local media session
        amsMediaSession = AmsMediaSession(this) { command -> connectionManager.ams.sendCommand(command) }
        scope.launch {
            connectionManager.ams.state.collect { state -> amsMediaSession.update(state) }
        }

        // Start the attribute request processor
        startRequestProcessor()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START, null -> {
                // Try to reconnect to bonded iPhone
                tryReconnectBonded()
            }
            ACTION_CONNECT -> {
                val address = intent.getStringExtra(EXTRA_DEVICE_ADDRESS)
                if (address != null) {
                    val device = scanner.let {
                        val manager = getSystemService(BLUETOOTH_SERVICE) as android.bluetooth.BluetoothManager
                        manager.adapter.getRemoteDevice(address)
                    }
                    connectionManager.connect(device)
                }
            }
            ACTION_DISCONNECT -> {
                stopAdvertising()
                connectionManager.disconnect()
            }
            ACTION_RECONNECT -> {
                tryReconnectBonded()
            }
            ACTION_PERFORM_NOTIFICATION_ACTION -> {
                val uid = intent.getLongExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_UID, -1)
                val actionId = intent.getIntExtra(EXTRA_ACTION_ID, -1)
                if (uid != -1L && actionId != -1) {
                    performNotificationAction(uid, actionId, intent.getIntExtra(NotificationActionReceiver.EXTRA_CARD, 0))
                }
            }
            ACTION_SEND_QUICK_REPLY -> {
                val replyText = intent.getStringExtra(EXTRA_QUICK_REPLY_TEXT) ?: return START_STICKY
                val callerName = intent.getStringExtra("caller_name") ?: "Unknown"
                val payload = QuickReplyPayload.build(callerName, replyText)
                Log.i(TAG, "Sending quick reply via BLE")
                connectionManager.writeQuickReply(payload)
            }
            ACTION_SEND_MESSAGE_REPLY -> {
                val payload = intent.getStringExtra(EXTRA_QUICK_REPLY_TEXT) ?: return START_STICKY
                val card = intent.getIntExtra(NotificationActionReceiver.EXTRA_CARD, 0)
                connectionManager.writeQuickReply(payload) { sent ->
                    if (sent) cancelCard(card)
                    val note = if (sent) say(R.string.reply_ready) else say(R.string.reply_not_sent)
                    android.widget.Toast.makeText(this, note, android.widget.Toast.LENGTH_LONG).show()
                }
            }
            ACTION_CLEAR_ALL -> {
                Log.i(TAG, "Clearing all notifications (${activeNotificationIds.size} tracked)")
                activeNotificationIds.clear(notificationManager::cancel, ::cancelSummary)
                conversations.clear()
                chatPace.clear()
                notificationManager.cancel(NOTIFICATION_ID_CALL)
            }
            ACTION_STOP -> {
                stopAdvertising()
                connectionManager.disconnect()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_STICKY
    }

    /** An app was opened on either device: the records waiting for the next batch go now. */
    private fun sendHealthNow() {
        if (_healthControlReady.value) healthCollector.flush { scope.launch { healthSyncManager.sendNow() } }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        localDismiss = null
        readChat = null
        chatOf = null
        super.onDestroy()
        healthSyncRequester = null
        _healthControlReady.value = false
        try {
            unregisterReceiver(connectionManager.bondStateReceiver)
        } catch (_: IllegalArgumentException) { }
        try {
            unregisterReceiver(bluetoothStateReceiver)
        } catch (_: IllegalArgumentException) { }
        try {
            unregisterReceiver(batteryReceiver)
        } catch (_: IllegalArgumentException) { }
        try {
            unregisterReceiver(phoneLeftReceiver)
        } catch (_: IllegalArgumentException) { }
        getSystemService(AlarmManager::class.java).cancel(phoneLeftAlarm())
        amsMediaSession.release()
        NotificationSettingsStore.setHistoryEnabled(false)
        healthCollector.stop()
        healthConnectReader.stop()
        connectionManager.destroy()
        advertiser.close()
        attributeRequestQueue.close()
        scope.cancel()
        _sharedConnectionState.value = ConnectionState.Idle
        ToolsPages.refreshStatus(this, battery = false)
    }

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = WatchTools.onBattery(intent)
    }

    // ---- The iPhone stayed behind (off unless chosen in settings) ----

    /** An audio or a picture that the user sent from the iPhone. Its content stays in memory. */
    private fun showShared(shared: Shared) {
        SharedPlayer.take(shared)
        val open = PendingIntent.getActivity(this, SHARED_ID, Intent(this, MainActivity::class.java).putExtra("wearbridge_page", "shared")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val text = say(if (shared.picture) R.string.shared_picture_ready else R.string.shared_audio_ready)
        notificationManager.notify(SHARED_ID, NotificationCompat.Builder(this, AncsApplication.CHANNEL_MESSAGES)
            .setSmallIcon(R.drawable.ic_chat_reply)
            .setContentTitle(say(if (shared.picture) R.string.shared_picture else R.string.shared_audio))
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            // Its own group, or Android joins it to others and silences it
            .setGroup("shared")
            .setContentIntent(open).setAutoCancel(true).build())
    }

    /** One alarm for each lost link, and only with the setting on: nothing repeats and nothing stays awake. */
    private fun watchTheLink(connected: Boolean) {
        val lost = phoneLeft.onLink(connected)
        val alarms = getSystemService(AlarmManager::class.java)
        if (connected) {
            alarms.cancel(phoneLeftAlarm())
            notificationManager.cancel(PHONE_LEFT_ID)
        } else if (lost && NotificationSettingsStore.state.value.phoneLeft) {
            alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + PhoneLeft.WAIT_MS, phoneLeftAlarm())
        }
    }

    private fun phoneLeftAlarm(): PendingIntent = PendingIntent.getBroadcast(this, 0, Intent(ACTION_PHONE_LEFT).setPackage(packageName),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private val phoneLeftReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val settings = NotificationSettingsStore.state.value
            val now = java.time.LocalTime.now()
            val bluetooth = getSystemService(android.bluetooth.BluetoothManager::class.java)?.adapter
            if (!phoneLeft.isDue(
                    wanted = settings.phoneLeft, onPurpose = connectionManager.isUserDisconnected, bluetoothOn = bluetooth?.isEnabled == true,
                    charging = getSystemService(BatteryManager::class.java)?.isCharging == true,
                    quiet = settings.quietHours.contains(now.hour * 60 + now.minute)
                )) return
            val open = PendingIntent.getActivity(this@AncsService, PHONE_LEFT_ID, Intent(this@AncsService, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val text = say(R.string.left_text)
            notificationManager.notify(PHONE_LEFT_ID, NotificationCompat.Builder(this@AncsService, AncsApplication.CHANNEL_OTHER)
                .setSmallIcon(R.drawable.ic_phone)
                .setContentTitle(say(R.string.left_title))
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                // Its own group, or Android joins it to others and silences it
                .setGroup("phone_left")
                .setContentIntent(open).setAutoCancel(true).build())
        }
    }

    /**
     * A Bluetooth restart (toggle, stack crash, OTA, some OEM co-processor handovers) kills
     * every GATT client without an onConnectionStateChange callback, so the service stayed
     * in Connecting/Connected with a dead BluetoothGatt. Reset on OFF, reconnect on ON.
     */
    private val bluetoothStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> {
                    Log.w(TAG, "Bluetooth going off: resetting connection")
                    stopAdvertising()
                    advertiser.close()
                    connectionManager.onBluetoothOff()
                }
                BluetoothAdapter.STATE_ON -> {
                    Log.i(TAG, "Bluetooth on: reconnecting")
                    // ADVERTISE mode: restart on the live stack (no-op in AUTO_CONNECT)
                    stopAdvertising()
                    startAdvertisingForBondedIPhone()
                    connectionManager.onBluetoothOn()
                }
            }
        }
    }

    /**
     * [ReconnectMode.ADVERTISE] only: advertise as an ANCS accessory until a bonded iPhone links
     * in, then attach the GATT client to that link. No-op in the default AUTO_CONNECT mode.
     */
    private fun startAdvertisingForBondedIPhone() {
        if (ReconnectMode.get(this) != ReconnectMode.ADVERTISE) return
        if (connectionManager.isUserDisconnected) return
        if (advertiseJob?.isActive == true) return
        advertiseJob = scope.launch {
            while (isActive) {
                try {
                    withTimeoutOrNull(ADVERTISE_REFRESH_MS) {
                        advertiser.advertise(background = true).collect { device ->
                            // Unbonded devices only get in through the pairing screen
                            if (device.bondState == BluetoothDevice.BOND_BONDED) {
                                Log.i(TAG, "Bonded iPhone reconnected")
                                connectionManager.onIncomingLink(device)
                            } else {
                                Log.i(TAG, "Ignoring incoming link from unbonded device")
                            }
                        }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.w(TAG, "Advertising unavailable: ${e.message}")
                    delay(ADVERTISE_RETRY_MS)
                }
            }
        }
    }

    private fun stopAdvertising() {
        advertiseJob?.cancel()
        advertiseJob = null
    }

    /** Dismisses the call screen, Telecom call and call notification. */
    private fun endActiveCall() {
        activeCallUid = -1
        HandsFreeChannel.release()
        vibrator.cancel()
        notificationManager.cancel(NOTIFICATION_ID_CALL)
        AncsConnectionService.endActiveCall()
        sendBroadcast(Intent(IncomingCallActivity.ACTION_CALL_ENDED).apply {
            setPackage(packageName)
        })
    }

    private fun tryReconnectBonded() {
        val device = connectionManager.getBondedIPhone()
        if (device != null && ReconnectMode.get(this) == ReconnectMode.ADVERTISE) {
            Log.i(TAG, "Found bonded device, advertising for it")
            connectionManager.allowReconnect()
            startAdvertisingForBondedIPhone()
        } else if (device != null) {
            Log.i(TAG, "Found bonded device")
            connectionManager.reconnect(device)
        } else {
            Log.i(TAG, "No bonded iPhone found")
        }
    }

    private fun handleNotificationSourceEvent(data: ByteArray) {
        val event = NotificationSourceParser.parse(data) ?: run {
            Log.w(TAG, "Failed to parse NS event")
            return
        }

        Log.d(TAG, "NS event: id=${event.eventId} cat=${event.categoryId} uid=${event.notificationUid}")

        when {
            event.isAdded || event.isModified -> {
                removals.added(event.notificationUid)
                // Skip pre-existing notifications at the NS level — don't even
                // fetch attributes. This avoids GATT writes that trigger system haptics.
                if (event.isPreExisting) {
                    Log.d(TAG, "Skipping pre-existing NS event uid=${event.notificationUid}")
                    return
                }

                // Also skip during grace period (non-flagged backlog)
                val now = System.currentTimeMillis()
                if ((now - subscriptionTime) < reconnectionGracePeriodMs && !event.isIncomingCall) {
                    Log.d(TAG, "Skipping NS event during grace period uid=${event.notificationUid}")
                    return
                }

                // MODIFIED on active call = call was answered on iPhone.
                // Transition the call overlay to "Active on iPhone" state.
                if (event.isModified && event.isIncomingCall && activeCallUid == event.notificationUid) {
                    Log.i(TAG, "Call MODIFIED (answered on iPhone) uid=${event.notificationUid}")
                    if (!callOnWatch) { callAudio.answeredOnPhone(); HandsFreeChannel.leave() }
                    vibrator.cancel()
                    // Cancel the CallStyle notification — no longer ringing
                    notificationManager.cancel(NOTIFICATION_ID_CALL)
                    // Stop ringing in Telecom too: while its call rings it holds a
                    // FULL_WAKE_LOCK, keeping the screen on for the whole call
                    AncsConnectionService.endActiveCall()
                    // Tell the activity to transition to "active call" UI
                    sendBroadcast(Intent(IncomingCallActivity.ACTION_CALL_ANSWERED).apply {
                        setPackage(packageName)
                    })
                    return
                }

                if (event.isIncomingCall) {
                    // IMMEDIATELY show call screen — don't wait for attribute fetch.
                    // The NS payload already tells us it's a call. We'll update
                    // the caller name later if attributes arrive in time.
                    Log.i(TAG, "Incoming call NS event (cat=1) uid=${event.notificationUid} — showing call screen NOW")
                    showIncomingCall(AncsNotification(
                        uid = event.notificationUid,
                        categoryId = event.categoryId,
                        eventFlags = event.eventFlags,
                        appIdentifier = "com.apple.mobilephone",
                        title = say(R.string.incoming_call),
                        subtitle = null,
                        message = "",
                        date = null,
                        appDisplayName = say(R.string.app_phone),
                        positiveActionLabel = "Answer",
                        negativeActionLabel = "Decline"
                    ))
                }

                // Build list of attributes to request
                val attrs = mutableListOf(
                    AncsConstants.ATTR_APP_IDENTIFIER,
                    AncsConstants.ATTR_TITLE,
                    AncsConstants.ATTR_SUBTITLE,
                    AncsConstants.ATTR_MESSAGE,
                    AncsConstants.ATTR_DATE
                )
                if (event.hasPositiveAction) attrs.add(AncsConstants.ATTR_POSITIVE_ACTION_LABEL)
                if (event.hasNegativeAction) attrs.add(AncsConstants.ATTR_NEGATIVE_ACTION_LABEL)

                // Enqueue attribute fetch (for all notifications including calls)
                scope.launch {
                    attributeRequestQueue.send(AttributeRequest(event, attrs))
                }
            }
            event.isRemoved -> {
                // Cancel the Android notification and remove from tracking
                removals.removed(event.notificationUid)
                takeOff(event.notificationUid)
                if (event.notificationUid == ongoingCallUid) {
                    Log.i(TAG, "Call in progress ended uid=${event.notificationUid}")
                    clearOngoingCall()
                }

                // If this was the call on screen, dismiss everything (not for another
                // call ending while a second one rings: call waiting).
                if (activeCallUid == event.notificationUid) {
                    Log.i(TAG, "Call ended (REMOVE) uid=${event.notificationUid}")
                    endActiveCall()
                }
            }
        }
    }

    /**
     * Handle call state pushed from the iOS companion app via BLE.
     * This is the "Live Call Status" feature — more reliable than ANCS MODIFIED events.
     * Values: 0x00=idle, 0x01=ringing, 0x02=active (answered), 0x03=ended
     */
    private fun handleCompanionCallState(data: ByteArray) {
        if (data.isEmpty()) return
        val state = data[0]
        Log.i(TAG, "Companion call state: ${when (state) {
            AncsConstants.CALL_STATE_RINGING -> "ringing"
            AncsConstants.CALL_STATE_ACTIVE -> "active"
            AncsConstants.CALL_STATE_ENDED -> "ended"
            else -> "idle"
        }}")

        when (state) {
            AncsConstants.CALL_STATE_ACTIVE -> {
                // Call was answered on iPhone — transition overlay
                if (activeCallUid != -1L) {
                    Log.i(TAG, "Companion: call answered on iPhone, transitioning overlay")
                    if (!callOnWatch) { callAudio.answeredOnPhone(); HandsFreeChannel.leave() }
                    vibrator.cancel()
                    notificationManager.cancel(NOTIFICATION_ID_CALL)
                    AncsConnectionService.endActiveCall()
                    sendBroadcast(Intent(IncomingCallActivity.ACTION_CALL_ANSWERED).apply {
                        setPackage(packageName)
                    })
                }
            }
            AncsConstants.CALL_STATE_ENDED -> {
                // Call ended on iPhone — dismiss everything
                if (activeCallUid != -1L) {
                    Log.i(TAG, "Companion: call ended on iPhone, dismissing overlay")
                    activeCallUid = -1
                    HandsFreeChannel.release()
                    vibrator.cancel()
                    notificationManager.cancel(NOTIFICATION_ID_CALL)
                    AncsConnectionService.endActiveCall()
                    sendBroadcast(Intent(IncomingCallActivity.ACTION_CALL_ENDED).apply {
                        setPackage(packageName)
                    })
                }
            }
        }
    }

    private fun handleDataSourceEvent(data: ByteArray) {
        val notification = attributeFetcher.onData(data)
        if (notification != null) {
            scope.launch {
                postNotification(notification)
            }
        }
    }

    private fun startRequestProcessor() {
        requestProcessorJob = scope.launch {
            for (request in attributeRequestQueue) {
                processAttributeRequest(request)
            }
        }
    }

    /**
     * The response comes through dataSourceEvents -> handleDataSourceEvent; this only returns
     * once it is complete (or given up on), so the next request cannot overlap with it.
     */
    private suspend fun processAttributeRequest(request: AttributeRequest) {
        // The iPhone has nothing to answer about one that already left
        if (request.event.notificationUid in removals) return
        if (!attributeFetcher.fetch(request.event, request.requestedAttributes)) {
            Log.w(TAG, "No attributes for uid=${request.event.notificationUid}")
        }
    }

    private suspend fun postNotification(notification: AncsNotification) {
        val isPreExisting = notification.eventFlags and AncsConstants.EVENT_FLAG_PRE_EXISTING != 0

        // Resolve app display name if not cached
        val appName = resolveAppName(notification.appIdentifier)
        // It ended, or was read, while its text was on the way
        if (notification.uid in removals) return
        val updatedNotification = notification.copy(appDisplayName = appName)
        // Listed in settings even when blocked, so the user can unblock it
        NotificationSettingsStore.noteApp(notification.appIdentifier, appName ?: notification.appIdentifier)

        // Detect incoming calls by category OR by message content
        // WhatsApp sends calls as cat=4 (Social) with "☎" or "Incoming" in message
        // Regular phone may send as cat=1 (IncomingCall) or cat=2 with "Incoming" content
        val callApps = setOf(
            "net.whatsapp.WhatsApp", "net.whatsapp.WhatsAppSMB",
            "com.apple.mobilephone", "com.apple.facetime"
        )
        val isIncomingCall = CallDetection.isIncomingCall(
            categoryId = notification.categoryId,
            appIdentifier = notification.appIdentifier,
            title = notification.title,
            message = notification.message,
            hasPositiveAction = notification.positiveActionLabel != null,
            callApps = callApps
        )

        if (isIncomingCall) {
            Log.i(TAG, "Showing incoming call screen")
            showIncomingCall(updatedNotification)
            return
        }

        // Skip pre-existing notifications — they're already on the phone.
        if (isPreExisting) {
            Log.d(TAG, "Skipping pre-existing notification uid=${notification.uid}")
            return
        }

        // iOS re-adds some notifications under a new uid without the PreExisting flag
        // (the Phone app's missed call, after every call). Announce each one once.
        if (redeliveryFilter.isRedelivery(notification)) {
            Log.d(TAG, "Skipping redelivered notification uid=${notification.uid}")
            return
        }

        // Per-app Allow / Silent / Block. Calls were handled above and are never filtered here.
        val settings = NotificationSettingsStore.state.value
        val appId = notification.appIdentifier
        val now = System.currentTimeMillis()
        val minute = java.time.Instant.ofEpochMilli(now).atZone(java.time.ZoneId.systemDefault()).toLocalTime().toSecondOfDay() / 60
        val decision = NotificationPolicy.decide(
            mode = settings.modes[appId] ?: AppAlertMode.ALLOW,
            ancsSilentFlag = NotificationPolicy.isAncsSilent(notification.eventFlags),
            categoryId = notification.categoryId,
            quiet = settings.quietHours.contains(minute), favorite = appId in settings.favorites,
            mutedUntil = settings.mutedUntil[appId] ?: 0L, now = now
        )
        if (!decision.display) {
            takeOff(notification.uid)
            Log.d(TAG, "Blocked by app setting uid=${notification.uid}")
            return
        }

        // Grace period and pre-existing checks are now done at the NS event level
        // (handleNotificationSourceEvent) so we never even fetch attributes for those.

        val senderName = notification.title.ifEmpty { notification.appDisplayName ?: notification.appIdentifier }
        val rawPreview = notification.message.ifEmpty { notification.subtitle ?: "" }
        val messagePreview = NotificationPreview.body(NotificationSettingsStore.isPreviewHidden(), rawPreview)
        val notifTime = parseAncsDate(notification.date)
        gone.remove(notification.uid)
        val isMessage = Conversations.covers(appId) && !NotificationPolicy.isCallCategory(notification.categoryId) && messagePreview.isNotEmpty()
        val chat = if (isMessage) {
            conversations.add(updatedNotification, messagePreview, notifTime, NotificationSettingsStore.isPreviewHidden(), ::shownLines)
        } else null
        // Being read right now: it also goes on the screen
        ChatPage.open?.takeIf { it.card == chat?.card }?.let { page ->
            chat?.messages?.firstOrNull { it.uid == notification.uid }?.let { ChatPage.open = page.with(it, updatedNotification.title) }
        }
        postCard(updatedNotification, senderName, messagePreview, notifTime, chat, decision.silent)

        // Session-only history (opt-in). Stores the same redacted text that was shown.
        if (decision.recordHistory) {
            NotificationSettingsStore.recordShown(HistoryEntry(
                uid = notification.uid,
                appId = notification.appIdentifier,
                appName = appName ?: notification.appIdentifier,
                title = senderName,
                body = messagePreview,
                timeMs = notifTime
            ))
        }
    }

    /** The card of one notification, or of the whole [chat] it belongs to. [again]: something left it, nothing new to announce. */
    private fun postCard(notification: AncsNotification, senderName: String, messagePreview: String, notifTime: Long,
                         chat: Conversations.Chat?, silent: Boolean, again: Boolean = false) {
        val settings = NotificationSettingsStore.state.value
        val appId = notification.appIdentifier
        val appName = notification.appDisplayName
        // Route alarm/timer apps to the schedule channel regardless of ANCS category
        val alarmApps = setOf("com.apple.mobiletimer", "com.apple.reminders", "com.apple.mobilecal")
        val baseChannel = if (notification.appIdentifier in alarmApps) {
            AncsApplication.CHANNEL_SCHEDULE
        } else {
            AncsApplication.channelForCategory(notification.categoryId)
        }
        val isCall = NotificationPolicy.isCallCategory(notification.categoryId)
        val haptic = if (isCall || silent) AppHaptic.DEFAULT else settings.haptics[appId] ?: AppHaptic.DEFAULT
        val channelId = AncsApplication.hapticChannel(notificationManager, baseChannel, haptic)
        val group = if (settings.grouped && !isCall && appId.isNotBlank()) {
            "ancs_app_${java.util.UUID.nameUUIDFromBytes(appId.toByteArray())}"
        } else null
        val iconResId = AppIconMapper.getIconResId(notification.appIdentifier, notification.categoryId)
        val notifId = chat?.card ?: notificationIdForUid(notification.uid)

        val contentIntent = PendingIntent.getActivity(
            this, notifId,
            Intent(this, MainActivity::class.java)
                .setAction(if (chat != null) NotificationActionReceiver.ACTION_OPEN_CHAT else NotificationActionReceiver.ACTION_LOCAL_DISMISS)
                .putExtra(NotificationActionReceiver.EXTRA_CARD, notifId),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        // Android keeps this many in a notification; the screen of the chat has the rest
        val lines = chat?.messages?.takeLast(NotificationCompat.MessagingStyle.MAXIMUM_RETAINED_MESSAGES).orEmpty()

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(iconResId)
            .addExtras(android.os.Bundle().apply {
                putString("wearbridge.app", appId)
                // Only numbers: with them a service that started again still knows what to take off
                if (chat != null) putLongArray(EXTRA_UIDS, lines.map { it.uid ?: -1L }.toLongArray())
            })
            .setContentTitle(chat?.name?.ifEmpty { null } ?: senderName)
            .setContentText(if (chat?.isGroup == true) "$senderName: $messagePreview" else messagePreview)
            .setSubText(appName ?: notification.appIdentifier)
            .setTicker("$senderName: $messagePreview")
            .setWhen(notifTime)
            .setShowWhen(true)
            // The screen of the chat takes it off, once it has read it
            .setAutoCancel(chat == null)
            .setContentIntent(contentIntent)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(androidCategory(notification.categoryId))
            // Preserve distinct keys by default. In grouped mode only children alert.
            .setGroup(group ?: "ancs_$notifId")
            .setGroupAlertBehavior(if (group == null) NotificationCompat.GROUP_ALERT_ALL else NotificationCompat.GROUP_ALERT_CHILDREN)
            .setDeleteIntent(PendingIntent.getBroadcast(this, notifId,
                NotificationActionReceiver.intent(this, NotificationActionReceiver.ACTION_LOCAL_DISMISS, notification.uid, notifId),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .setSound(android.provider.Settings.System.DEFAULT_NOTIFICATION_URI)

        // MessagingStyle — Samsung One UI Watch renders this with message body
        // in the heads-up overlay, matching native Android-paired notification style.
        // BigTextStyle only shows body in expanded view, not the overlay.
        if (messagePreview.isNotEmpty()) {
            fun person(name: String) = androidx.core.app.Person.Builder().setName(name.ifEmpty { senderName }).build()
            val style = NotificationCompat.MessagingStyle(person(if (chat?.isGroup == true) say(R.string.chat_you) else senderName))
                // Without a conversation title, OnePlus's watch UI prints "null" in the header
                .setConversationTitle(if (chat?.isGroup == true) chat.name else appName ?: notification.appIdentifier)
                .setGroupConversation(chat?.isGroup == true)
            if (chat == null) style.addMessage(messagePreview, notifTime, person(senderName))
            lines.forEach { style.addMessage(it.text, it.time, person(it.sender)) }
            builder.setStyle(style)
        }

        if (!isCall && MessageReply.supports(appId)) {
            val replyIntent = NotificationActionReceiver.intent(this, NotificationActionReceiver.ACTION_REPLY, notification.uid, notifId)
                .putExtra(NotificationActionReceiver.EXTRA_APP, appId)
                .putExtra(NotificationActionReceiver.EXTRA_SENDER, notification.title)
            // Mutable: the system adds the dictated or typed text to it
            val pending = PendingIntent.getBroadcast(this, notifId + 1_000_000, replyIntent,
                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            builder.addAction(NotificationCompat.Action.Builder(R.drawable.ic_chat_reply, say(R.string.guide_reply), pending)
                .addRemoteInput(androidx.core.app.RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).setLabel(say(R.string.guide_reply)).build())
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                .setAllowGeneratedReplies(true)
                .build())
        }

        // Add action buttons if available
        if (notification.positiveActionLabel != null) {
            val positiveIntent = PendingIntent.getBroadcast(
                this, notifId,
                NotificationActionReceiver.intent(this, NotificationActionReceiver.ACTION_POSITIVE, notification.uid, notifId),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            builder.addAction(R.drawable.ic_check, notification.positiveActionLabel, positiveIntent)
        }

        if (notification.negativeActionLabel != null) {
            val negativeIntent = PendingIntent.getBroadcast(
                this, notifId + 500_000,
                NotificationActionReceiver.intent(this, NotificationActionReceiver.ACTION_NEGATIVE, notification.uid, notifId),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            builder.addAction(R.drawable.ic_close, notification.negativeActionLabel, negativeIntent)
        }

        // Quiet schedules, explicit mutes and iPhone silence suppress all alert effects.
        if (silent) builder.setSilent(true)
        // A busy chat: its card, already on the watch, takes the message without another alert
        val calm = chat != null && !again && !silent && settings.calmChats && !chatPace.alerts(chat.card, SystemClock.elapsedRealtime())
        if (again || calm) builder.setOnlyAlertOnce(true)

        if (notification.categoryId == AncsConstants.CATEGORY_ACTIVE_CALL) {
            showAsOngoingCall(notification, senderName, notifId, builder)
        }

        if (group != null) {
            val live = notificationManager.activeNotifications.filter { it.tag == null }.mapTo(mutableSetOf()) { it.id }
            activeNotificationIds.reconcile(live, ::cancelSummary)
        }
        val needsSummary = activeNotificationIds.post(notifId, group, ::evict, ::cancelSummary)
        notificationManager.notify(notifId, builder.build())
        if (group != null && needsSummary) {
            val summary = NotificationCompat.Builder(this, baseChannel)
                .addExtras(android.os.Bundle().apply { putString("wearbridge.app", appId) })
                .setSmallIcon(iconResId).setContentTitle(appName ?: "WearBridge")
                .setGroup(group).setGroupSummary(true).setSilent(true).setOnlyAlertOnce(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).build()
            notificationManager.notify(group, GROUP_SUMMARY_ID, summary)
        }
    }

    private fun evict(card: Int) {
        notificationManager.cancel(card)
        chatPace.forget(card)
        conversations.drop(card)
    }

    private fun forgetCard(card: Int) {
        activeNotificationIds.remove(card, ::cancelSummary)
        chatPace.forget(card)
        conversations.drop(card)
    }

    private fun cancelCard(card: Int) {
        notificationManager.cancel(card)
        forgetCard(card)
    }

    /** The iPhone no longer has this one: its card goes, or only its line when it is part of a conversation. */
    private fun takeOff(uid: Long) {
        val chat = conversations.remove(uid) ?: return if (takeOffShown(uid)) Unit else cancelCard(notificationIdForUid(uid))
        if (chat.messages.isEmpty()) return cancelCard(chat.card)
        // Reading a chat on the iPhone takes them off one after another: drawn once, at the end
        val left = chat.messages.size
        scope.launch {
            delay(400)
            if (conversations[chat.card] !== chat || chat.messages.size != left) return@launch
            val last = chat.messages.last()
            postCard(chat.latest, last.sender, last.text, last.time, chat, silent = false, again = true)
        }
    }

    /** The same for a card posted before this service started: nothing remembers it but the card. False when there is none. */
    private fun takeOffShown(uid: Long): Boolean {
        val shown = notificationManager.activeNotifications.firstOrNull { it.tag == null && uid in shownUids(it.notification) } ?: return false
        gone += uid
        val uids = shownUids(shown.notification)
        val left = uids.indices.filter { uids[it] !in gone }
        val old = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(shown.notification)
        if (left.none { uids[it] >= 0 } || old == null || old.messages.size != uids.size) { cancelCard(shown.id); return true }
        val style = NotificationCompat.MessagingStyle(old.user).setConversationTitle(old.conversationTitle).setGroupConversation(old.isGroupConversation)
        left.forEach { style.addMessage(old.messages[it]) }
        notificationManager.notify(shown.id, NotificationCompat.Builder(this, shown.notification).setStyle(style).setOnlyAlertOnce(true)
            .addExtras(android.os.Bundle().apply { putLongArray(EXTRA_UIDS, left.map { uids[it] }.toLongArray()) }).build())
        return true
    }

    /** Taken off after a restart. Android may skip some of many quick redraws, so the card alone is not enough. */
    private val gone = mutableSetOf<Long>()

    private fun shownCard(card: Int): Notification? = notificationManager.activeNotifications.firstOrNull { it.id == card && it.tag == null }?.notification
    private fun shownUids(card: Notification?): List<Long> = card?.extras?.getLongArray(EXTRA_UIDS)?.toList().orEmpty()

    /** What a card already shows, for a service that started again. */
    private fun shownLines(card: Int): List<Conversations.Message> {
        val shown = shownCard(card) ?: return emptyList()
        val lines = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(shown)?.messages.orEmpty()
        val uids = shownUids(shown).takeIf { it.size == lines.size }
        return lines.mapIndexedNotNull { index, line ->
            val text = line.text?.toString() ?: return@mapIndexedNotNull null
            val uid = uids?.get(index)?.takeIf { it >= 0 }
            if (uid != null && uid in gone) null
            else Conversations.Message(uid, line.person?.name?.toString().orEmpty(), text, line.timestamp)
        }
    }

    private fun cancelSummary(group: String) = notificationManager.cancel(group, GROUP_SUMMARY_ID)

    @SuppressLint("WakelockTimeout")
    private fun showIncomingCall(notification: AncsNotification) {
        val callerName = notification.title.ifEmpty { say(R.string.incoming_call) }
        val appName = notification.appDisplayName ?: say(R.string.app_phone)

        // Track active call UID to avoid duplicate showIncomingCall calls
        if (activeCallUid == notification.uid) {
            // Already showing — just update caller name if it changed
            if (callerName != say(R.string.incoming_call)) {
                activeCallerName = callerName
                currentCall = CurrentCall(notification.uid, callerName)
                AncsConnectionService.activeConnection?.updateCallerName(callerName)
                // Also update the IncomingCallActivity via broadcast
                sendBroadcast(Intent(IncomingCallActivity.ACTION_CALLER_NAME_UPDATED).apply {
                    setPackage(packageName)
                    putExtra(IncomingCallActivity.EXTRA_CALLER_NAME, callerName)
                })
                Log.i(TAG, "Updated caller display")
            }
            return
        }
        activeCallUid = notification.uid
        activeCallerName = callerName
        currentCall = CurrentCall(notification.uid, callerName)
        callOnWatch = false
        // Its sound can only come to the watch through this channel, so open it while it rings,
        // unless it belongs to the headphones of the iPhone
        if (handsFree.allowed()) {
            callAudio.rings()
            scope.launch {
                HandsFreeChannel.await(CallAudio.WAIT_MS) { !callAudio.waiting }
                if (activeCallUid == notification.uid && !callAudio.staysOnPhone) HandsFreeChannel.want(this@AncsService)
            }
        }

        // 1. Report to Telecom framework — self-managed connection allows
        //    our foreground service to launch activities while ringing
        AncsConnectionService.reportIncomingCall(
            this, notification.uid, callerName, appName
        )

        // 2. Directly launch call activity — the Telecom self-managed connection
        //    grants us the background activity start exception
        val callIntent = Intent(this, IncomingCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_NO_USER_ACTION or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(IncomingCallActivity.EXTRA_CALLER_NAME, callerName)
            putExtra(IncomingCallActivity.EXTRA_NOTIFICATION_UID, notification.uid)
            putExtra(IncomingCallActivity.EXTRA_APP_NAME, appName)
        }
        try {
            startActivity(callIntent)
            Log.i(TAG, "Started IncomingCallActivity directly")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start IncomingCallActivity: ${e.message}")
        }

        // 3. Post CallStyle notification as fallback
        val fullScreenPendingIntent = PendingIntent.getActivity(
            this, 0, callIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val answerPendingIntent = PendingIntent.getActivity(
            this, 1, callIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val declinePendingIntent = PendingIntent.getBroadcast(
            this, 2,
            NotificationActionReceiver.intent(this, NotificationActionReceiver.ACTION_NEGATIVE, notification.uid, NOTIFICATION_ID_CALL),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val caller = androidx.core.app.Person.Builder()
            .setName(callerName)
            .setImportant(true)
            .build()
        val callNotification = NotificationCompat.Builder(this, AncsApplication.CHANNEL_INCOMING_CALL)
            .setSmallIcon(R.drawable.ic_phone)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(Notification.CATEGORY_CALL)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .setOngoing(true)
            .setAutoCancel(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    caller, declinePendingIntent, answerPendingIntent
                )
            )
            .build()
        notificationManager.notify(NOTIFICATION_ID_CALL, callNotification)
        Log.i(TAG, "Posted CallStyle notification")
    }


    /** True when the call was answered here, with its audio on the watch. */
    private fun answerOnWatch(uid: Long): Boolean {
        if (!handsFree.hasCall()) return false
        // Telecom answers the first ringing call, so this app's own copy of it has to go first
        AncsConnectionService.endActiveCall()
        if (callAnswering.answer() != CallAnswering.Route.WATCH) return false
        Log.i(TAG, "Call answered on the watch through hands-free")
        callOnWatch = true
        vibrator.cancel()
        notificationManager.cancel(NOTIFICATION_ID_CALL)
        startActivity(Intent(this, ActiveCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(ActiveCallActivity.EXTRA_CALLER_NAME, activeCallerName)
            putExtra(ActiveCallActivity.EXTRA_NOTIFICATION_UID, uid)
            putExtra(ActiveCallActivity.EXTRA_ON_WATCH, true)
        })
        return true
    }

    private fun performNotificationAction(uid: Long, actionId: Int, card: Int = 0) {
        if (uid == activeCallUid && actionId == AncsConstants.ACTION_POSITIVE.toInt() && handsFree.allowed()) {
            vibrator.cancel()
            scope.launch {
                // Answered quickly, the channel may still be opening
                val ready = HandsFreeChannel.await(ANSWER_WAIT_MS) { uid != activeCallUid || callAudio.staysOnPhone || handsFree.hasCall() }
                if (uid != activeCallUid || ready && !callAudio.staysOnPhone && answerOnWatch(uid)) return@launch
                Log.i(TAG, "The iPhone answers: its headphones have the sound, or there is no hands-free call")
                performAncsAction(uid, actionId)
            }
            return
        }
        // A ringing call is always declined through ANCS: Telecom would hang up another call in progress
        if (uid == ongoingCallUid && actionId == AncsConstants.ACTION_NEGATIVE.toInt() && callOnWatch &&
            callAnswering.decline() == CallAnswering.Route.WATCH) return
        // Clearing a conversation clears all of it, also when the message of the button already left
        val all = if (actionId == AncsConstants.ACTION_NEGATIVE.toInt()) {
            (conversations[card] ?: conversations.find(uid))?.messages?.mapNotNull { it.uid } ?: shownUids(shownCard(card)).filter { it >= 0 && it !in gone }
        } else emptyList()
        all.ifEmpty { listOf(uid) }.forEach { performAncsAction(it, actionId) }
    }

    private fun performAncsAction(uid: Long, actionId: Int) {
        if (!pendingActions.add(uid)) return
        val data = ControlPointWriter.buildPerformNotificationAction(uid, actionId)
        scope.launch {
            try {
                if (!connectionManager.writeControlPoint(data)) {
                    Log.w(TAG, "Notification action failed; retaining controls")
                    return@launch
                }
                if (uid == activeCallUid) vibrator.cancel()
                takeOff(uid)
            } finally {
                pendingActions.remove(uid)
            }
        }
    }

    private fun resolveAppName(appIdentifier: String): String? {
        if (appIdentifier.isEmpty()) return null
        appNameCache[appIdentifier]?.let { return it }

        // For now, derive a readable name from the bundle ID
        // A full implementation would use GetAppAttributes, but that requires
        // another CP/DS round trip. We use a simple mapping instead.
        val name = knownAppNames[appIdentifier] ?: run {
            // Extract last component: "com.apple.MobileSMS" -> "MobileSMS"
            appIdentifier.substringAfterLast(".")
        }
        appNameCache[appIdentifier] = name
        return name
    }

    private fun buildNotificationText(notification: AncsNotification): String {
        return buildString {
            if (notification.title.isNotEmpty()) {
                append(notification.title)
            }
            if (!notification.subtitle.isNullOrEmpty()) {
                if (isNotEmpty()) append(": ")
                append(notification.subtitle)
            }
            if (notification.message.isNotEmpty()) {
                if (isNotEmpty()) append("\n")
                append(notification.message)
            }
        }
    }

    private fun parseAncsDate(date: String?): Long {
        if (date == null) return System.currentTimeMillis()
        return try {
            val sdf = java.text.SimpleDateFormat("yyyyMMdd'T'HHmmss", java.util.Locale.US)
            sdf.parse(date)?.time ?: System.currentTimeMillis()
        } catch (_: Exception) {
            System.currentTimeMillis()
        }
    }

    /**
     * A call in progress on the iPhone: pin its notification and publish it as an ongoing
     * activity, so the watch face shows a chip that opens a screen with a hang-up button.
     * Swiping the notification away would otherwise lose the only way to end the call
     * from the watch.
     */
    private fun showAsOngoingCall(
        notification: AncsNotification,
        callerName: String,
        notifId: Int,
        builder: NotificationCompat.Builder
    ) {
        val touchIntent = PendingIntent.getActivity(
            this, notifId,
            Intent(this, ActiveCallActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(ActiveCallActivity.EXTRA_CALLER_NAME, callerName)
                putExtra(ActiveCallActivity.EXTRA_NOTIFICATION_UID, notification.uid)
                putExtra(ActiveCallActivity.EXTRA_END_LABEL, notification.negativeActionLabel)
                putExtra(ActiveCallActivity.EXTRA_ON_WATCH, callOnWatch)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        builder
            .setOngoing(true)
            .setAutoCancel(false)
            .setCategory(Notification.CATEGORY_CALL)
            .setContentIntent(touchIntent)
            // The user just answered on the iPhone; no need to buzz the watch about it
            .setSilent(true)

        OngoingActivity.Builder(applicationContext, notifId, builder)
            .setStaticIcon(R.drawable.ic_phone)
            .setTouchIntent(touchIntent)
            .setStatus(Status.Builder().addTemplate(callerName).build())
            .build()
            .apply(applicationContext)

        ongoingCallUid = notification.uid
        Log.i(TAG, "Showing call in progress as ongoing activity uid=${notification.uid}")
    }

    private fun clearOngoingCall() {
        ongoingCallUid = -1
        sendBroadcast(Intent(ActiveCallActivity.ACTION_ACTIVE_CALL_ENDED).apply {
            setPackage(packageName)
        })
    }

    private fun androidCategory(categoryId: Int): String = when (categoryId) {
        AncsConstants.CATEGORY_INCOMING_CALL -> Notification.CATEGORY_CALL
        AncsConstants.CATEGORY_MISSED_CALL -> Notification.CATEGORY_MISSED_CALL
        AncsConstants.CATEGORY_VOICEMAIL -> Notification.CATEGORY_VOICEMAIL
        AncsConstants.CATEGORY_SOCIAL -> Notification.CATEGORY_SOCIAL
        AncsConstants.CATEGORY_SCHEDULE -> Notification.CATEGORY_EVENT
        AncsConstants.CATEGORY_EMAIL -> Notification.CATEGORY_EMAIL
        else -> Notification.CATEGORY_MESSAGE
    }

    private fun buildServiceNotification(text: String): Notification {
        val intent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, AncsApplication.CHANNEL_SERVICE)
            .setSmallIcon(R.drawable.ic_notification_default)
            .setContentTitle("WearBridge")
            .setContentText(text)
            .setContentIntent(intent)
            .setOngoing(true)
            .setSilent(true)
            .build()
    }

    private val knownAppNames get() = mapOf(
        // Apple Apps
        "com.apple.MobileSMS" to say(R.string.channel_messages),
        "com.apple.mobilephone" to say(R.string.app_phone),
        "com.apple.mobilemail" to "Mail",
        "com.apple.mobilecal" to say(R.string.home_calendar),
        "com.apple.facetime" to "FaceTime",
        "com.apple.reminders" to "Reminders",
        "com.apple.news" to "News",
        "com.apple.mobilenotes" to "Notes",
        "com.apple.Health" to say(R.string.guide_health),
        "com.apple.Fitness" to "Fitness",
        "com.apple.weather" to say(R.string.home_weather),
        "com.apple.Maps" to say(R.string.home_maps),
        "com.apple.Music" to say(R.string.home_music),
        "com.apple.stocks" to "Stocks",
        "com.apple.camera" to say(R.string.home_camera),
        "com.apple.Passbook" to "Wallet",
        "com.apple.Preferences" to "Settings",
        "com.apple.mobiletimer" to "Clock",
        "com.apple.podcasts" to "Podcasts",
        "com.apple.findmy" to "Find My",
        "com.apple.Photos" to "Photos",
        "com.apple.TestFlight" to "TestFlight",
        "com.apple.AppStore" to "App Store",
        "com.apple.Passwords" to "Passwords",
        "com.apple.tips" to "Tips",
        "com.apple.shortcuts" to "Shortcuts",
        "com.apple.Home" to "Home",
        "com.apple.iBooks" to "Books",
        "com.apple.tv" to "TV",
        "com.apple.ScreenTimeNotifications" to "Screen Time",

        // Messaging
        "net.whatsapp.WhatsApp" to "WhatsApp",
        "net.whatsapp.WhatsAppSMB" to "WhatsApp Business",
        "org.telegram.Telegram" to "Telegram",
        "com.facebook.Messenger" to "Messenger",
        "org.whispersystems.signal" to "Signal",
        "com.slack.Slack" to "Slack",
        "com.hammerandchisel.discord" to "Discord",

        // Social
        "com.atebits.Tweetie2" to "X",
        "com.burbn.instagram" to "Instagram",
        "com.facebook.Facebook" to "Facebook",
        "com.linkedin.LinkedIn" to "LinkedIn",
        "com.zhiliaoapp.musically" to "TikTok",
        "com.toyopagroup.picaboo" to "Snapchat",
        "com.burbn.barcelona" to "Threads",
        "com.reddit.Reddit" to "Reddit",

        // Email & Productivity
        "com.google.Gmail" to "Gmail",
        "com.microsoft.Office.Outlook" to "Outlook",
        "com.google.calendar" to "Google Calendar",
        "notion.id" to "Notion",
        "com.grammarly.keyboard" to "Grammarly",

        // Google Apps
        "com.google.GoogleMobile" to "Google",
        "com.google.Maps" to "Google Maps",
        "com.google.Drive" to "Google Drive",
        "com.google.Photos" to "Google Photos",
        "com.google.photos" to "Google Photos",
        "com.google.Home" to "Google Home",
        "com.google.chrome.ios" to "Chrome",
        "com.google.ios.youtube" to "YouTube",

        // Entertainment & Media
        "com.spotify.client" to "Spotify",
        "com.shazam.Shazam" to "Shazam",

        // Ride-sharing & Delivery
        "com.ubercab.UberClient" to "Uber",
        "com.ubercab.UberEats" to "Uber Eats",

        // Finance & Banking
        "au.com.westpac.ConsultWPC" to "Westpac",
        "au.com.westpac.banking" to "Westpac",
        "com.stake.stake" to "Stake",
        "au.com.hellostake" to "Stake",
        "com.afterpay.afterpay-consumer" to "Afterpay",

        // Health & Fitness
        "com.anytimefitness.club" to "Anytime Fitness",
        "com.anytimefitness.atfmobile" to "Anytime Fitness",
        "au.com.hotdoc.app" to "HotDoc",
        "com.hotdoc.patient" to "HotDoc",

        // Telecom
        "com.jio.myjio" to "Jio",
        "com.ril.ajio" to "Jio",

        // Shopping & Services
        "au.com.auspost" to "AusPost",
        "com.auspost.MyPost" to "AusPost",

        // Smart Home
        "com.philips.hue.gen4" to "Hue",
        "com.signify.hue.blue" to "Hue",

        // Gaming
        "com.microsoft.smartglass" to "Xbox",
        "com.microsoft.xboxapp" to "Xbox",

        // VPN
        "com.surfshark.vpnclient" to "Surfshark",

        // Other
        "com.producthunt.ProductHuntApp" to "Product Hunt",
        "com.github.stormcrow" to "GitHub",
    )
}
