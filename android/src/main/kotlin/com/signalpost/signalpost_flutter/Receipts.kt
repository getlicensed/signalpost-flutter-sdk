package com.signalpost.signalpost_flutter

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/** Where receipts go, set from Dart by `setReceiptTarget` (CHANNEL.md). */
internal data class ReceiptTarget(val apiUrl: String, val clientKey: String, val deviceId: String)

/**
 * Posts `POST /v1/events/received` once per Signalpost push, on its own thread so display never waits for it.
 * A failed post is logged and not retried; the server's received count is best effort.
 */
internal object Receipts {
    private const val TIMEOUT_MS = 5_000
    private const val WAIT_MS = 8_000L

    private val executor = Executors.newSingleThreadExecutor()

    /** Starts the post and returns it, or null when there is nothing to send. */
    fun send(context: Context, message: PushMessage): Future<*>? {
        val notificationId = message.data["signalpost_notification_id"] ?: return null
        val target = Store.receiptTarget(context) ?: return null
        if (!Store.claimReceived(context, notificationId)) return null
        val receivedAt = Date()
        return executor.submit {
            try {
                post(target, notificationId, receivedAt)
            } catch (t: Throwable) {
                Log.w(TAG, "Could not post the received receipt", t)
            }
        }
    }

    /** Keeps the messaging service alive until the post finishes, so the process is not reclaimed mid-request. */
    fun await(receipt: Future<*>?) {
        try {
            receipt?.get(WAIT_MS, TimeUnit.MILLISECONDS)
        } catch (t: Throwable) {
            Log.w(TAG, "Gave up waiting for the received receipt", t)
        }
    }

    private fun post(target: ReceiptTarget, notificationId: String, receivedAt: Date) {
        val body = JSONObject()
            .put("notification_id", notificationId)
            .put("device_id", target.deviceId)
            .put("received_at", iso8601(receivedAt))
            .toString()
            .toByteArray(Charsets.UTF_8)
        val conn = URL(target.apiUrl.trimEnd('/') + "/v1/events/received").openConnection() as HttpURLConnection
        try {
            conn.requestMethod = "POST"
            conn.connectTimeout = TIMEOUT_MS
            conn.readTimeout = TIMEOUT_MS
            conn.doOutput = true
            conn.setRequestProperty("Authorization", "Bearer ${target.clientKey}")
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setFixedLengthStreamingMode(body.size)
            conn.outputStream.use { it.write(body) }
            val status = conn.responseCode
            if (status !in 200..299) Log.w(TAG, "Received receipt answered HTTP $status")
        } finally {
            conn.disconnect()
        }
    }

    private fun iso8601(date: Date): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }
            .format(date)
}
