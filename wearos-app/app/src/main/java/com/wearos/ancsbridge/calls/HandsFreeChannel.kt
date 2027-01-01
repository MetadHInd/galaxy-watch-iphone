package com.wearos.ancsbridge.calls

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import com.wearos.ancsbridge.ble.BleConnectionManager
import kotlinx.coroutines.delay

/**
 * Opens and closes the watch's hands-free channel as [CallChannel] says. It is the classic Bluetooth channel that
 * carries a call's sound; once it is open the watch's own phone system does the rest.
 *
 * Android has no public way to ask for it, so the two calls go by name, and the watch has to allow them once:
 * see "Calls on the watch" in README.md. Without that the calls stay on the iPhone, as before.
 */
@SuppressLint("MissingPermission", "StaticFieldLeak")
object HandsFreeChannel {

    private const val TAG = "HandsFreeChannel"
    /** BluetoothProfile.HEADSET_CLIENT, hidden. */
    private const val HEADSET_CLIENT = 16
    private const val TICK_MS = 400L

    private val rules = CallChannel()
    private val handler = Handler(Looper.getMainLooper())
    private var context: Context? = null
    private var proxy: BluetoothProfile? = null
    private var awake: PowerManager.WakeLock? = null
    private val ticker = Runnable { tick() }

    /** A call rings or is about to be dialled: open the channel. */
    fun want(context: Context) {
        val app = context.applicationContext
        handler.post {
            this.context = app
            stayAwake(app)
            val idle = !rules.active
            rules.want(SystemClock.elapsedRealtime())
            if (idle) {
                app.getSystemService(BluetoothManager::class.java)?.adapter?.getProfileProxy(app, listener, HEADSET_CLIENT)
                handler.removeCallbacks(ticker)
                handler.post(ticker)
            }
        }
    }

    /** Nothing rings any more. */
    fun release() = change(CallChannel::release)

    /** The call was answered on the iPhone. */
    fun leave() = change(CallChannel::leave)

    private fun change(how: CallChannel.() -> Unit) {
        handler.post {
            if (!rules.active) return@post
            context?.let(::stayAwake)
            rules.how()
        }
    }

    /** True as soon as the watch's phone system can place a call, or has the ringing one. */
    suspend fun await(withinMs: Long, ready: () -> Boolean): Boolean {
        val end = SystemClock.elapsedRealtime() + withinMs
        while (!ready()) {
            if (SystemClock.elapsedRealtime() >= end) return false
            delay(200)
        }
        return true
    }

    private val listener = object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(profile: Int, service: BluetoothProfile) {
            // The channel may already have been given up
            if (rules.active) proxy = service else dropProxy(service)
        }

        override fun onServiceDisconnected(profile: Int) { proxy = null }
    }

    private fun tick() {
        val app = context ?: return
        val service = proxy
        val iPhone = BleConnectionManager.bondedIPhone(app)
        val hasCall = HandsFreePhone(app).hasCall()
        if (service != null && iPhone != null) {
            when (rules.step(SystemClock.elapsedRealtime(), link(service, iPhone), hasCall)) {
                CallChannel.Do.OPEN -> Log.i(TAG, "Opening the call channel: ${ask(service, "connect", iPhone)}")
                CallChannel.Do.CLOSE -> Log.i(TAG, "Closing the call channel: ${ask(service, "disconnect", iPhone)}")
                null -> {}
            }
        } else rules.step(SystemClock.elapsedRealtime(), CallChannel.Link.MOVING, hasCall)
        if (rules.active) handler.postDelayed(ticker, TICK_MS) else {
            service?.let(::dropProxy)
            proxy = null
            awake?.takeIf { it.isHeld }?.release()
        }
    }

    private fun link(service: BluetoothProfile, iPhone: BluetoothDevice) = try {
        when (service.getConnectionState(iPhone)) {
            BluetoothProfile.STATE_CONNECTED -> CallChannel.Link.OPEN
            BluetoothProfile.STATE_DISCONNECTED -> CallChannel.Link.CLOSED
            else -> CallChannel.Link.MOVING
        }
    } catch (e: SecurityException) { CallChannel.Link.MOVING }

    private fun ask(service: BluetoothProfile, what: String, iPhone: BluetoothDevice): Boolean = try {
        service.javaClass.getMethod(what, BluetoothDevice::class.java).invoke(service, iPhone) == true
    } catch (e: ReflectiveOperationException) {
        Log.w(TAG, "The watch does not allow $what: ${(e.cause ?: e).javaClass.simpleName}")
        false
    }

    private fun dropProxy(service: BluetoothProfile) {
        context?.getSystemService(BluetoothManager::class.java)?.adapter?.closeProfileProxy(HEADSET_CLIENT, service)
    }

    /** Asleep, nobody would close the channel. The limit covers a call that never comes; a call keeps the watch awake itself. */
    private fun stayAwake(app: Context) {
        val lock = awake ?: app.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "wearbridge:call").apply { setReferenceCounted(false) }.also { awake = it }
        lock.acquire(CallChannel.WITHOUT_CALL_MS + 5_000)
    }
}
