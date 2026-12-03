package com.signalpost.signalpost_flutter

import android.app.ActivityManager
import android.util.Log
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.UUID

class SignalpostMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        try {
            Store.saveToken(this, token)
            EventHub.emit(mapOf("type" to "token", "token" to token))
        } catch (t: Throwable) {
            Log.e(TAG, "Could not handle a new push token", t)
        }
    }

    override fun onMessageReceived(remote: RemoteMessage) {
        val message = try {
            PushMessage.from(remote, packageName)
        } catch (t: Throwable) {
            Log.e(TAG, "Could not read a push message", t)
            return
        }
        val receipt = try {
            Receipts.send(this, message)
        } catch (t: Throwable) {
            Log.e(TAG, "Could not start the received receipt", t)
            null
        }
        try {
            handle(message)
        } catch (t: Throwable) {
            Log.e(TAG, "Could not handle a push message", t)
        } finally {
            Receipts.await(receipt)
        }
    }

    private fun handle(message: PushMessage) {
        val received = mapOf("type" to "received", "payload" to message.toPayload())
        if (message.isSilent) {
            EventHub.emit(received, bufferWithoutListener = false)
            return
        }
        if (EventHub.isListening && isAppInForeground()) {
            val handle = UUID.randomUUID().toString()
            val show = ForegroundGate.await(handle, message) {
                EventHub.emit(
                    mapOf("type" to "foreground", "handle" to handle, "payload" to message.toPayload()),
                    bufferWithoutListener = false,
                )
            }
            if (show) NotificationDisplay.show(this, message)
            return
        }
        NotificationDisplay.show(this, message)
        EventHub.emit(received, bufferWithoutListener = false)
    }

    private fun isAppInForeground(): Boolean {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        return info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }
}
