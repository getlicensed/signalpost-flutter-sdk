package com.signalpost.signalpost_flutter

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Reads the push subscription id the previous push SDK left on this install, so the first
 * registration can claim the device imported under that id. Read-only: nothing is written or
 * deleted. Not verified on a device; the layout comes from the OneSignal Android SDK 5.x source
 * (SharedPreferences "OneSignal", key MODEL_STORE_config, field pushSubscriptionId, with
 * MODEL_STORE_subscriptions as a fallback).
 */
internal object PreviousProvider {
    private const val PREFS = "OneSignal"

    fun subscriptionId(context: Context): String? = try {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        fromConfig(prefs.getString("MODEL_STORE_config", null))
            ?: fromSubscriptions(prefs.getString("MODEL_STORE_subscriptions", null))
    } catch (t: Throwable) {
        null
    }

    internal fun fromConfig(json: String?): String? {
        val models = parse(json) ?: return null
        for (i in 0 until models.length()) {
            val id = models.optJSONObject(i)?.optString("pushSubscriptionId").orEmpty()
            if (usable(id)) return id
        }
        return null
    }

    internal fun fromSubscriptions(json: String?): String? {
        val models = parse(json) ?: return null
        for (i in 0 until models.length()) {
            val m: JSONObject = models.optJSONObject(i) ?: continue
            val id = m.optString("id")
            if (m.optString("type") == "PUSH" && usable(id)) return id
        }
        return null
    }

    private fun parse(json: String?): JSONArray? = json?.let { runCatching { JSONArray(it) }.getOrNull() }

    // Ids starting with "local-" were never confirmed by the provider's server, so no export holds them.
    private fun usable(id: String) = id.isNotEmpty() && id.length <= 128 && !id.startsWith("local-")
}
