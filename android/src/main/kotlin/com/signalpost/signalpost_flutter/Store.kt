package com.signalpost.signalpost_flutter

import android.content.Context
import org.json.JSONArray

internal object Store {
    private const val TOKEN = "token"
    private const val PERMISSION_ASKED = "permission_asked"
    private const val RECEIPT_URL = "receipt_api_url"
    private const val RECEIPT_KEY = "receipt_client_key"
    private const val RECEIPT_DEVICE = "receipt_device_id"
    private const val RECEIVED = "received_ids"
    private const val RECEIVED_CAPACITY = 200

    private fun prefs(context: Context) =
        context.getSharedPreferences("signalpost_flutter", Context.MODE_PRIVATE)

    fun token(context: Context): String? = prefs(context).getString(TOKEN, null)

    fun saveToken(context: Context, token: String) = prefs(context).edit().putString(TOKEN, token).apply()

    fun permissionAsked(context: Context): Boolean = prefs(context).getBoolean(PERMISSION_ASKED, false)

    fun markPermissionAsked(context: Context) = prefs(context).edit().putBoolean(PERMISSION_ASKED, true).apply()

    fun receiptTarget(context: Context): ReceiptTarget? {
        val p = prefs(context)
        return ReceiptTarget(
            apiUrl = p.getString(RECEIPT_URL, null) ?: return null,
            clientKey = p.getString(RECEIPT_KEY, null) ?: return null,
            deviceId = p.getString(RECEIPT_DEVICE, null) ?: return null,
        )
    }

    fun saveReceiptTarget(context: Context, target: ReceiptTarget?) {
        val edit = prefs(context).edit()
        if (target == null) {
            edit.remove(RECEIPT_URL).remove(RECEIPT_KEY).remove(RECEIPT_DEVICE)
        } else {
            edit.putString(RECEIPT_URL, target.apiUrl)
                .putString(RECEIPT_KEY, target.clientKey)
                .putString(RECEIPT_DEVICE, target.deviceId)
        }
        edit.apply()
    }

    /** Records [notificationId] and returns true the first time it is seen; remembers the latest 200. */
    @Synchronized
    fun claimReceived(context: Context, notificationId: String): Boolean {
        val p = prefs(context)
        val ids = runCatching { JSONArray(p.getString(RECEIVED, "[]")) }.getOrDefault(JSONArray())
        val seen = (0 until ids.length()).map { ids.optString(it) }
        if (notificationId in seen) return false
        val next = (seen + notificationId).takeLast(RECEIVED_CAPACITY)
        p.edit().putString(RECEIVED, JSONArray(next).toString()).commit()
        return true
    }
}
