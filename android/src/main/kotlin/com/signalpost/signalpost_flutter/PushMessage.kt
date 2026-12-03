package com.signalpost.signalpost_flutter

import com.google.firebase.messaging.RemoteMessage
import org.json.JSONArray
import org.json.JSONObject
import kotlin.random.Random

internal data class NotificationFields(
    val title: String?,
    val body: String?,
    val image: String?,
    val channelId: String?,
    val color: String?,
    val icon: String?,
    val sound: String?,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "title" to title,
        "body" to body,
        "image" to image,
        "channelId" to channelId,
        "color" to color,
        "icon" to icon,
        "sound" to sound,
    )
}

internal data class Button(val id: String, val text: String, val icon: String?)

/** One FCM message, with the display fields resolved from the notification block or the `signalpost_*` data keys. */
internal class PushMessage(
    val data: Map<String, String>,
    val notification: NotificationFields?,
    val collapseKey: String?,
    val messageId: String?,
) {
    val title: String? get() = notification?.title ?: data["signalpost_title"]
    val body: String? get() = notification?.body ?: data["signalpost_body"]
    val image: String? get() = notification?.image ?: data["signalpost_image"]
    val channelId: String? get() = notification?.channelId ?: data["signalpost_channel"]
    val color: String? get() = notification?.color ?: data["signalpost_color"]
    val icon: String? get() = notification?.icon ?: data["signalpost_icon"]
    val sound: String? get() = notification?.sound ?: data["signalpost_sound"]
    val largeIcon: String? get() = data["signalpost_large_icon"]
    val visibility: String? get() = data["signalpost_visibility"]
    val group: String? get() = data["signalpost_group"]
    val groupMessage: String? get() = data["signalpost_group_message"]

    val isSilent: Boolean
        get() = notification == null && data["signalpost_title"] == null && data["signalpost_body"] == null

    val androidNotificationId: Int =
        (data["signalpost_notification_id"] ?: messageId)?.hashCode() ?: Random.nextInt()

    val buttons: List<Button>
        get() = runCatching {
            val array = JSONArray(data["signalpost_buttons"] ?: return emptyList())
            (0 until array.length()).mapNotNull { i ->
                val o = array.optJSONObject(i) ?: return@mapNotNull null
                val id = o.optString("id").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                val text = o.optString("text").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                Button(id, text, o.optString("icon").takeIf { it.isNotEmpty() })
            }.take(3)
        }.getOrDefault(emptyList())

    fun toPayload(): Map<String, Any?> = mapOf(
        "format" to "fcm",
        "data" to data,
        "notification" to notification?.toMap(),
        "collapseKey" to collapseKey,
        "messageId" to messageId,
        "androidNotificationId" to if (isSilent) null else androidNotificationId,
    )

    companion object {
        fun from(remote: RemoteMessage, packageName: String): PushMessage {
            val n = remote.notification
            return PushMessage(
                data = remote.data.toMap(),
                notification = n?.let {
                    NotificationFields(
                        title = it.title,
                        body = it.body,
                        image = it.imageUrl?.toString(),
                        channelId = it.channelId,
                        color = it.color,
                        icon = it.icon,
                        sound = it.sound,
                    )
                },
                collapseKey = realCollapseKey(remote.collapseKey, packageName),
                messageId = remote.messageId,
            )
        }

        /** FCM reports the package name as the collapse key of messages sent without one. */
        fun realCollapseKey(key: String?, packageName: String): String? =
            key?.takeIf { it.isNotEmpty() && it != packageName && it != "do_not_collapse" }
    }
}

internal object Json {
    fun encode(map: Map<String, Any?>): String = JSONObject(map).toString()

    fun decode(json: String): Map<String, Any?> = toMap(JSONObject(json))

    private fun toMap(o: JSONObject): Map<String, Any?> =
        o.keys().asSequence().associateWith { key ->
            when (val v = o.get(key)) {
                JSONObject.NULL -> null
                is JSONObject -> toMap(v)
                else -> v
            }
        }
}
