package com.signalpost.signalpost_flutter

import android.content.Context

internal object Store {
    private const val TOKEN = "token"
    private const val PERMISSION_ASKED = "permission_asked"

    private fun prefs(context: Context) =
        context.getSharedPreferences("signalpost_flutter", Context.MODE_PRIVATE)

    fun token(context: Context): String? = prefs(context).getString(TOKEN, null)

    fun saveToken(context: Context, token: String) = prefs(context).edit().putString(TOKEN, token).apply()

    fun permissionAsked(context: Context): Boolean = prefs(context).getBoolean(PERMISSION_ASKED, false)

    fun markPermissionAsked(context: Context) = prefs(context).edit().putBoolean(PERMISSION_ASKED, true).apply()
}
