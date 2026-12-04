package com.signalpost.signalpost_flutter

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/** Opens the links of in-app message buttons. */
internal object UrlOpener {
    /**
     * The Custom Tabs protocol extra. A VIEW intent that carries it, even with a null binder, asks the
     * browser for a tab drawn over the app, so the plugin needs no androidx.browser dependency. A browser
     * without Custom Tabs ignores it and opens the page normally.
     */
    private const val EXTRA_SESSION = "android.support.customtabs.extra.SESSION"

    /** Schemes that run code or read local data; the server and the Dart side refuse the same list. */
    private val DENIED_SCHEMES = setOf("javascript", "data", "file", "content", "intent", "vbscript", "blob", "about", "chrome")

    fun open(context: Context, activity: Activity?, url: String, inApp: Boolean): Boolean {
        val uri = Uri.parse(url)
        val scheme = uri.scheme?.lowercase()
        if (scheme != null && scheme in DENIED_SCHEMES) return false
        val intent = Intent(Intent.ACTION_VIEW, uri)
        if (inApp && (uri.scheme == "http" || uri.scheme == "https")) {
            intent.putExtras(Bundle().apply { putBinder(EXTRA_SESSION, null) })
        }
        return try {
            if (activity != null) activity.startActivity(intent)
            else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }
}
