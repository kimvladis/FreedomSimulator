package com.freedomsimulator.android

import java.util.Locale

/** Build configuration, mirroring FreedomSimulator-iOS/AppConfig.swift. */
object AppConfig {
    /** The Freedom mini-app. Prod apollo is VPN-only since OPS-66 (miniapp.freedomgpt.kz is closed). */
    const val DEFAULT_MINI_APP_URL = "https://apollo.int.freedomgpt.kz/"

    /** hermes named-account login (FAIA-1865); generate-token has no route outside the cluster. */
    const val DEFAULT_TOKEN_ENDPOINT = "https://hermes.int.freedomgpt.kz/api/auth/login"

    /** FREEDOM_MINIAPP_URL from local.properties, e.g. http://10.0.2.2:5173/ for a dev server. */
    val miniAppUrl: String
        get() = BuildConfig.FREEDOM_MINIAPP_URL.ifBlank { DEFAULT_MINI_APP_URL }

    /** FREEDOM_API_ENDPOINT from local.properties: another hermes's /api/auth/login for test or stage. */
    val apiEndpoint: String
        get() = BuildConfig.FREEDOM_API_ENDPOINT.ifBlank { DEFAULT_TOKEN_ENDPOINT }

    val environmentName: String
        get() = if (BuildConfig.DEBUG) "Development" else "Production"

    val buildString: String
        get() = "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})"

    /**
     * Hosts treated as a local dev server: self-signed HTTPS is trusted for them. 10.0.2.2 is the
     * emulator's alias for the Mac running it (localhost inside the emulator is the emulator).
     */
    private val localHosts = setOf("localhost", "127.0.0.1", "10.0.2.2")

    fun isLocalHost(host: String?): Boolean =
        host != null && host.lowercase(Locale.ROOT) in localHosts
}

/** SharedPreferences file and keys; names match the iOS UserDefaults keys. */
object Prefs {
    const val FILE = "simulator"
    const val LOGIN = "hermesLogin"
    const val PASSWORD_ENCRYPTED = "hermesPasswordEncrypted"
    const val THEME_INDEX = "themeIndex"
    const val LANGUAGE_INDEX = "languageIndex"
}
