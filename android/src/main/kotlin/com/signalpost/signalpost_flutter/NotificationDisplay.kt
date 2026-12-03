package com.signalpost.signalpost_flutter

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.random.Random

internal object NotificationDisplay {
    const val ACTION_OPEN = "com.signalpost.NOTIFICATION_OPENED"
    const val EXTRA_PAYLOAD = "signalpost_payload"
    const val EXTRA_ACTION_ID = "signalpost_action_id"
    const val EXTRA_DISMISS_ID = "signalpost_dismiss_id"
    const val EXTRA_DISMISS_TAG = "signalpost_dismiss_tag"

    private const val DEFAULT_CHANNEL = "signalpost_default"
    private const val DEFAULT_CHANNEL_NAME = "General"
    private const val META_ICON = "com.signalpost.default_notification_icon"
    private const val META_COLOR = "com.signalpost.default_notification_color"
    private const val IMAGE_TIMEOUT_MS = 5_000
    private const val IMAGE_MAX_BYTES = 5 * 1024 * 1024
    private const val IMAGE_MAX_PX = 1440

    private val requestCodes = AtomicInteger(Random.nextInt())

    /** For work that may block on the network, off the main thread. */
    val executor = Executors.newSingleThreadExecutor()

    /** Builds and posts the notification. Blocks while the big picture downloads. */
    @SuppressLint("MissingPermission")
    fun show(context: Context, message: PushMessage) {
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) {
            Log.w(TAG, "Notifications are disabled for this app; not showing the push")
            return
        }
        val channelId = ensureChannel(context, message.channelId ?: DEFAULT_CHANNEL)
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(smallIcon(context, message.icon))
            .setContentTitle(message.title)
            .setContentText(message.body)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)

        accentColor(context, message.color)?.let(builder::setColor)
        visibility(message.visibility)?.let(builder::setVisibility)
        message.largeIcon?.let { largeIcon(context, it) }?.let { builder.setLargeIcon(it) }

        val picture = message.image?.let(::downloadImage)
        when {
            picture != null -> builder.setStyle(
                NotificationCompat.BigPictureStyle().bigPicture(picture).setSummaryText(message.body),
            )
            message.body != null -> builder.setStyle(NotificationCompat.BigTextStyle().bigText(message.body))
        }

        when (val sound = message.sound) {
            null, "default" -> {}
            "none" -> builder.setSilent(true)
            else -> soundUri(context, sound)?.let(builder::setSound)
        }

        message.group?.let(builder::setGroup)
        openIntent(context, message, actionId = null)?.let(builder::setContentIntent)
        for (button in message.buttons) {
            builder.addAction(drawable(context, button.icon), button.text, openIntent(context, message, button.id))
        }

        val tag = message.collapseKey
        if (tag != null) cancelTagged(context, tag)
        manager.notify(tag, message.androidNotificationId, builder.build())
        message.group?.let { showGroupSummary(context, message, it, channelId) }
    }

    /**
     * Android stacks notifications of one group under a summary only when the app posts one. The summary text is
     * `signalpost_group_message` with `$[notif_count]` replaced by the number of notifications in the group.
     */
    @SuppressLint("MissingPermission")
    private fun showGroupSummary(context: Context, message: PushMessage, group: String, channelId: String) {
        val summaryId = summaryId(group)
        val count = active(context).count { it.notification.group == group && it.id != summaryId }
        if (count < 2) return
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(smallIcon(context, message.icon))
            .setGroup(group)
            .setGroupSummary(true)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
        accentColor(context, message.color)?.let(builder::setColor)
        visibility(message.visibility)?.let(builder::setVisibility)
        message.groupMessage?.replace("\$[notif_count]", count.toString())?.let { text ->
            builder.setContentText(text).setStyle(NotificationCompat.InboxStyle().setSummaryText(text))
        }
        launchIntent(context)?.let(builder::setContentIntent)
        NotificationManagerCompat.from(context).notify(summaryId, builder.build())
    }

    private fun summaryId(group: String) = "signalpost_group:$group".hashCode()

    private fun visibility(value: String?): Int? = when (value) {
        "public" -> NotificationCompat.VISIBILITY_PUBLIC
        "private" -> NotificationCompat.VISIBILITY_PRIVATE
        "secret" -> NotificationCompat.VISIBILITY_SECRET
        else -> null
    }

    /** `signalpost_large_icon` is an HTTPS image URL or a drawable name. */
    private fun largeIcon(context: Context, value: String): Bitmap? {
        if (value.contains("://")) return downloadImage(value)
        val id = drawable(context, value)
        return if (id == 0) null else BitmapFactory.decodeResource(context.resources, id)
    }

    /** A drawable or mipmap resource id by name, or 0. */
    private fun drawable(context: Context, name: String?): Int {
        if (name.isNullOrEmpty()) return 0
        val res = context.resources
        return res.getIdentifier(name, "drawable", context.packageName)
            .takeIf { it != 0 } ?: res.getIdentifier(name, "mipmap", context.packageName)
    }

    fun clearAll(context: Context) = NotificationManagerCompat.from(context).cancelAll()

    fun remove(context: Context, id: Int) {
        val manager = NotificationManagerCompat.from(context)
        active(context).filter { it.id == id }.forEach { manager.cancel(it.tag, it.id) }
        manager.cancel(id)
    }

    fun removeGroup(context: Context, group: String) {
        val manager = NotificationManagerCompat.from(context)
        active(context).filter { it.notification.group == group }.forEach { manager.cancel(it.tag, it.id) }
    }

    fun dismiss(context: Context, tag: String?, id: Int) = NotificationManagerCompat.from(context).cancel(tag, id)

    /** A newer message with the same collapse key replaces the older one, whatever its id. */
    private fun cancelTagged(context: Context, tag: String) {
        val manager = NotificationManagerCompat.from(context)
        active(context).filter { it.tag == tag }.forEach { manager.cancel(it.tag, it.id) }
    }

    private fun active(context: Context) =
        context.getSystemService(NotificationManager::class.java)?.activeNotifications.orEmpty()

    private fun ensureChannel(context: Context, id: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(NotificationManager::class.java)
            if (nm != null && nm.getNotificationChannel(id) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(id, DEFAULT_CHANNEL_NAME, NotificationManager.IMPORTANCE_HIGH),
                )
            }
        }
        return id
    }

    private fun smallIcon(context: Context, name: String?): Int {
        val id = drawable(context, name)
        if (id != 0) return id
        val meta = metaData(context)?.getInt(META_ICON, 0) ?: 0
        return if (meta != 0) meta else context.applicationInfo.icon
    }

    private fun accentColor(context: Context, value: String?): Int? {
        if (!value.isNullOrEmpty()) {
            try {
                return Color.parseColor(value)
            } catch (_: IllegalArgumentException) {
                Log.w(TAG, "Ignoring invalid notification colour $value")
            }
        }
        val res = metaData(context)?.getInt(META_COLOR, 0) ?: 0
        if (res == 0) return null
        return try {
            ContextCompat.getColor(context, res)
        } catch (e: Exception) {
            Log.w(TAG, "$META_COLOR does not name a colour resource", e)
            null
        }
    }

    private fun soundUri(context: Context, name: String): Uri? {
        val id = context.resources.getIdentifier(name.substringBeforeLast('.'), "raw", context.packageName)
        if (id == 0) return null
        return Uri.parse("${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/$id")
    }

    private fun metaData(context: Context) = try {
        context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA).metaData
    } catch (e: Exception) {
        null
    }

    /** Opens the app without reporting a click, for the group summary. */
    private fun launchIntent(context: Context): PendingIntent? {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        return PendingIntent.getActivity(
            context,
            requestCodes.incrementAndGet(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    /** Goes straight to the launcher activity: Android 12+ forbids starting activities from a broadcast trampoline. */
    private fun openIntent(context: Context, message: PushMessage, actionId: String?): PendingIntent? {
        val component = context.packageManager.getLaunchIntentForPackage(context.packageName)?.component
        if (component == null) {
            Log.e(TAG, "No launcher activity; notification taps cannot open the app")
            return null
        }
        val intent = Intent(ACTION_OPEN)
            .setComponent(component)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(EXTRA_PAYLOAD, Json.encode(message.toPayload()))
        if (actionId != null) {
            intent.putExtra(EXTRA_ACTION_ID, actionId)
                .putExtra(EXTRA_DISMISS_ID, message.androidNotificationId)
                .putExtra(EXTRA_DISMISS_TAG, message.collapseKey)
        }
        return PendingIntent.getActivity(
            context,
            requestCodes.incrementAndGet(),
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun downloadImage(url: String): Bitmap? {
        if (!url.startsWith("https://", ignoreCase = true)) {
            Log.w(TAG, "Skipping non-HTTPS notification image")
            return null
        }
        return try {
            val conn = URL(url).openConnection() as HttpURLConnection
            conn.connectTimeout = IMAGE_TIMEOUT_MS
            conn.readTimeout = IMAGE_TIMEOUT_MS
            try {
                if (conn.responseCode != HttpURLConnection.HTTP_OK) return null
                if (conn.contentLengthLong > IMAGE_MAX_BYTES) return null
                val bytes = conn.inputStream.use { readCapped(it) } ?: return null
                decodeScaled(bytes)
            } finally {
                conn.disconnect()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Could not load the notification image", t)
            null
        }
    }

    private fun readCapped(input: InputStream): ByteArray? {
        val out = ByteArrayOutputStream()
        val chunk = ByteArray(16 * 1024)
        while (true) {
            val n = input.read(chunk)
            if (n < 0) return out.toByteArray()
            if (out.size() + n > IMAGE_MAX_BYTES) return null
            out.write(chunk, 0, n)
        }
    }

    private fun decodeScaled(bytes: ByteArray): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        while (bounds.outWidth / sample > IMAGE_MAX_PX || bounds.outHeight / sample > IMAGE_MAX_PX) sample *= 2
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
    }
}
