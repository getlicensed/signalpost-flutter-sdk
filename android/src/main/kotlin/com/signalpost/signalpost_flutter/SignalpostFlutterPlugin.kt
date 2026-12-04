package com.signalpost.signalpost_flutter

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import java.util.Locale
import java.util.TimeZone

class SignalpostFlutterPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.NewIntentListener,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var context: Context
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var binding: ActivityPluginBinding? = null
    private var sink: EventChannel.EventSink? = null
    private val activity: Activity? get() = binding?.activity

    private val pendingPermissionResults = mutableListOf<Result>()
    private var lastPermission: String? = null

    private val resumeWatcher = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(a: Activity) {
            if (a === activity) safely("resume") { notePermission(permissionStatus()) }
        }
        override fun onActivityCreated(a: Activity, state: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityPaused(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
        override fun onActivityDestroyed(a: Activity) {}
    }

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        methods = MethodChannel(flutterPluginBinding.binaryMessenger, "signalpost_flutter").also {
            it.setMethodCallHandler(this)
        }
        events = EventChannel(flutterPluginBinding.binaryMessenger, "signalpost_flutter/events").also {
            it.setStreamHandler(this)
        }
        safely("attach") { lastPermission = permissionStatus() }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        onCancel(null)
        methods = null
        events = null
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        this.sink = sink
        EventHub.listen(sink)
    }

    override fun onCancel(arguments: Any?) {
        EventHub.cancel(sink)
        sink = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
        binding.addRequestPermissionsResultListener(this)
        safely("attach to activity") {
            binding.activity.application.registerActivityLifecycleCallbacks(resumeWatcher)
            handleIntent(binding.activity.intent)
        }
    }

    override fun onDetachedFromActivity() {
        val b = binding ?: return
        b.removeOnNewIntentListener(this)
        b.removeRequestPermissionsResultListener(this)
        safely("detach from activity") {
            b.activity.application.unregisterActivityLifecycleCallbacks(resumeWatcher)
            answerPermissionRequests()
        }
        binding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onNewIntent(intent: Intent): Boolean =
        try {
            handleIntent(intent)
        } catch (t: Throwable) {
            Log.e(TAG, "Could not handle a new intent", t)
            false
        }

    override fun onMethodCall(call: MethodCall, result: Result) {
        try {
            when (call.method) {
                "initialize" -> {
                    result.success(deviceInfo())
                    fetchToken()
                }
                "getPermission" -> result.success(permissionStatus().also(::notePermission))
                "requestPermission" -> requestPermission(call.argument<Boolean>("fallbackToSettings") == true, result)
                "canRequestPermission" -> result.success(canRequestPermission())
                "completeForegroundDisplay" -> {
                    ForegroundGate.complete(call.argument<String>("handle")!!, call.argument<Boolean>("display") == true)
                    result.success(null)
                }
                "displayNotification" -> {
                    ForegroundGate.takeHeld(call.argument<String>("handle")!!)?.let { message ->
                        NotificationDisplay.executor.execute {
                            safely("display held notification") { NotificationDisplay.show(context, message) }
                        }
                    }
                    result.success(null)
                }
                "clearAll" -> {
                    NotificationDisplay.clearAll(context)
                    result.success(null)
                }
                "removeNotification" -> {
                    NotificationDisplay.remove(context, call.argument<Int>("id")!!)
                    result.success(null)
                }
                "removeGroupedNotifications" -> {
                    NotificationDisplay.removeGroup(context, call.argument<String>("group")!!)
                    result.success(null)
                }
                "setReceiptTarget" -> {
                    val target = (call.arguments as? Map<*, *>)?.let { args ->
                        ReceiptTarget(
                            apiUrl = args["apiUrl"] as String,
                            clientKey = args["clientKey"] as String,
                            deviceId = args["deviceId"] as String,
                        )
                    }
                    Store.saveReceiptTarget(context, target)
                    result.success(null)
                }
                "openUrl" -> result.success(
                    UrlOpener.open(context, activity, call.argument<String>("url")!!, call.argument<Boolean>("inApp") == true),
                )
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "${call.method} failed", t)
            result.error("signalpost_error", t.message ?: t.javaClass.simpleName, null)
        }
    }

    private fun deviceInfo(): Map<String, Any?> {
        val locale = Locale.getDefault()
        val manufacturer = Build.MANUFACTURER.orEmpty()
        val model = Build.MODEL.orEmpty()
        return mapOf(
            "platform" to "android",
            "provider" to "fcm",
            "osVersion" to Build.VERSION.RELEASE,
            "deviceModel" to if (model.startsWith(manufacturer, ignoreCase = true)) model else "$manufacturer $model".trim(),
            "appVersion" to appVersion(),
            "language" to locale.toLanguageTag(),
            "timezone" to TimeZone.getDefault().id,
            "country" to locale.country.takeIf { it.length == 2 }?.uppercase(Locale.ROOT),
            "permission" to permissionStatus().also(::notePermission),
            "token" to Store.token(context),
            "legacyId" to PreviousProvider.subscriptionId(context),
        )
    }

    private fun appVersion(): String = try {
        @Suppress("DEPRECATION")
        context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
    } catch (e: PackageManager.NameNotFoundException) {
        ""
    }

    private fun fetchToken() {
        if (FirebaseApp.getApps(context).isEmpty() && FirebaseApp.initializeApp(context) == null) {
            Log.e(
                TAG,
                "Firebase is not configured, so this device gets no push token. Add google-services.json to " +
                    "android/app and apply the com.google.gms.google-services Gradle plugin in android/app/build.gradle.kts.",
            )
            return
        }
        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
            safely("token fetch") {
                val token = if (task.isSuccessful) task.result else null
                if (token.isNullOrEmpty()) {
                    Log.w(TAG, "Could not fetch the push token", task.exception)
                } else {
                    Store.saveToken(context, token)
                    EventHub.emit(mapOf("type" to "token", "token" to token))
                }
            }
        }
    }

    private fun permissionStatus(): String = when {
        NotificationManagerCompat.from(context).areNotificationsEnabled() -> GRANTED
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !Store.permissionAsked(context) -> NOT_DETERMINED
        else -> DENIED
    }

    private fun canRequestPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        if (permissionStatus() == GRANTED) return false
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return false
        if (!Store.permissionAsked(context)) return true
        val a = activity ?: return false
        return ActivityCompat.shouldShowRequestPermissionRationale(a, Manifest.permission.POST_NOTIFICATIONS)
    }

    private fun requestPermission(fallbackToSettings: Boolean, result: Result) {
        val status = permissionStatus()
        val a = activity
        if (status != GRANTED && a != null && canRequestPermission()) {
            pendingPermissionResults += result
            if (pendingPermissionResults.size == 1) {
                Store.markPermissionAsked(context)
                ActivityCompat.requestPermissions(
                    a,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    PERMISSION_REQUEST_CODE,
                )
            }
            return
        }
        if (fallbackToSettings && status == DENIED) openNotificationSettings()
        result.success(status)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        safely("permission result") { answerPermissionRequests() }
        return true
    }

    private fun answerPermissionRequests() {
        if (pendingPermissionResults.isEmpty()) return
        val status = permissionStatus()
        notePermission(status)
        pendingPermissionResults.toList().also { pendingPermissionResults.clear() }.forEach { it.success(status) }
    }

    private fun notePermission(status: String) {
        if (status == lastPermission) return
        lastPermission = status
        EventHub.emit(mapOf("type" to "permission", "permission" to status))
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
        }
        val a = activity
        if (a != null) a.startActivity(intent) else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Emits `click` for a notification tap and strips the extras so the same intent never fires twice. */
    private fun handleIntent(intent: Intent?): Boolean {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val extras = intent.extras ?: return false

        val payloadJson = extras.getString(NotificationDisplay.EXTRA_PAYLOAD)
        if (payloadJson != null) {
            val actionId = extras.getString(NotificationDisplay.EXTRA_ACTION_ID)
            if (extras.containsKey(NotificationDisplay.EXTRA_DISMISS_ID)) {
                NotificationDisplay.dismiss(
                    context,
                    extras.getString(NotificationDisplay.EXTRA_DISMISS_TAG),
                    extras.getInt(NotificationDisplay.EXTRA_DISMISS_ID),
                )
            }
            listOf(
                NotificationDisplay.EXTRA_PAYLOAD,
                NotificationDisplay.EXTRA_ACTION_ID,
                NotificationDisplay.EXTRA_DISMISS_ID,
                NotificationDisplay.EXTRA_DISMISS_TAG,
            ).forEach(intent::removeExtra)
            EventHub.emit(mapOf("type" to "click", "payload" to Json.decode(payloadJson), "actionId" to actionId))
            return true
        }

        if (extras.containsKey("signalpost_notification_id")) {
            val keys = extras.keySet().toList()
            val data = keys
                .filterNot { it.startsWith("google.") || it.startsWith("gcm.") || it == "from" || it == "collapse_key" }
                .mapNotNull { key -> extras.getString(key)?.let { key to it } }
                .toMap()
            val payload = mapOf(
                "format" to "fcm",
                "data" to data,
                "notification" to null,
                "collapseKey" to PushMessage.realCollapseKey(extras.getString("collapse_key"), context.packageName),
                "messageId" to extras.getString("google.message_id"),
                "androidNotificationId" to null,
            )
            keys.forEach(intent::removeExtra)
            EventHub.emit(mapOf("type" to "click", "payload" to payload, "actionId" to null))
            return true
        }
        return false
    }

    private inline fun safely(what: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            Log.e(TAG, "Failed during $what", t)
        }
    }

    private companion object {
        const val GRANTED = "granted"
        const val DENIED = "denied"
        const val NOT_DETERMINED = "not_determined"
        const val PERMISSION_REQUEST_CODE = 0x5197
    }
}
