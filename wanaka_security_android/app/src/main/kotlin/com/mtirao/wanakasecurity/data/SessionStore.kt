package com.mtirao.wanakasecurity.data

import android.content.Context

data class SavedSession(
    val token: String,
    val username: String,
    val serverUrl: String
)

class SessionStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(
        "wanaka_security_session",
        Context.MODE_PRIVATE
    )

    fun loadSession(): SavedSession? {
        val token = prefs.getString(KEY_TOKEN, null)?.takeIf { it.isNotBlank() } ?: return null
        val username = prefs.getString(KEY_USERNAME, null) ?: return null
        val serverUrl = prefs.getString(KEY_SERVER_URL, null) ?: DEFAULT_SERVER_URL
        return SavedSession(token = token, username = username, serverUrl = serverUrl)
    }

    fun saveSession(session: SavedSession) {
        prefs.edit()
            .putString(KEY_TOKEN, session.token)
            .putString(KEY_USERNAME, session.username)
            .putString(KEY_SERVER_URL, session.serverUrl)
            .apply()
    }

    fun clearSession() {
        prefs.edit()
            .remove(KEY_TOKEN)
            .remove(KEY_USERNAME)
            .apply()
    }

    fun loadLastServerUrl(): String =
        prefs.getString(KEY_SERVER_URL, DEFAULT_SERVER_URL) ?: DEFAULT_SERVER_URL

    fun saveLastServerUrl(url: String) {
        prefs.edit().putString(KEY_SERVER_URL, url).apply()
    }

    companion object {
        private const val KEY_TOKEN = "jwt_token"
        private const val KEY_USERNAME = "username"
        private const val KEY_SERVER_URL = "server_url"
        const val DEFAULT_SERVER_URL = "http://wanaka.local:8000"
    }
}
