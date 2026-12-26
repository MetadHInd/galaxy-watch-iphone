package com.wearos.ancsbridge.calls

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.util.Log

/** [WatchPhone] over Telecom. The system's hands-free client reports the iPhone's calls there. */
@SuppressLint("MissingPermission")
class HandsFreePhone(private val context: Context) : WatchPhone {

    companion object {
        private const val TAG = "HandsFreePhone"
        val PERMISSIONS = arrayOf(
            Manifest.permission.ANSWER_PHONE_CALLS,
            Manifest.permission.READ_PHONE_STATE,
            Manifest.permission.CALL_PHONE
        )
    }

    private val telecom: TelecomManager?
        get() = context.getSystemService(TelecomManager::class.java)

    fun allowed(): Boolean = PERMISSIONS.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    /** Managed calls only: this app's own ringing connection must not count as a hands-free call. */
    override fun hasCall(): Boolean = allowed() && attempt { telecom?.isInManagedCall } == true

    @Suppress("DEPRECATION")
    override fun answer(): Boolean = allowed() && attempt { telecom?.acceptRingingCall() } != null

    @Suppress("DEPRECATION")
    override fun end(): Boolean = allowed() && attempt { telecom?.endCall() } == true

    /** Only through the hands-free account. Without the link there is nothing that could place the call. */
    override fun dial(number: String): Boolean {
        val account = account() ?: return false
        val extras = Bundle().apply { putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, account) }
        return attempt { telecom?.placeCall(Uri.fromParts("tel", number, null), extras) } != null
    }

    fun linked(): Boolean = account() != null

    private fun account(): PhoneAccountHandle? =
        if (!allowed()) null
        else attempt { telecom?.callCapablePhoneAccounts }
            ?.firstOrNull { it.componentName.className.contains("hfp", ignoreCase = true) }

    private fun <T> attempt(block: () -> T?): T? = try {
        block()
    } catch (e: RuntimeException) {
        Log.w(TAG, "Telecom request failed: ${e.javaClass.simpleName}")
        null
    }
}
