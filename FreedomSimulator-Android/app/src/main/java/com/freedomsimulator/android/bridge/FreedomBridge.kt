package com.freedomsimulator.android.bridge

import android.content.Context
import com.freedomsimulator.android.auth.LoginCredentials
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * The native half of window.FreedomApp: builds the injected script and handles what the page
 * posts on the `freedomNative` / `freedomLog` channels. Port of FreedomBridge.swift plus the
 * message handler of FullscreenWebViewController.swift.
 *
 * All entry points are called on the main thread; results go back to the page through
 * [Host.evaluateJavascript], also on the main thread.
 */
class FreedomBridge(
    context: Context,
    private val scope: CoroutineScope,
    private val host: Host,
    private val credentials: LoginCredentials,
    private val apiEndpoint: String,
) {
    /** What the bridge needs from the screen hosting the WebView. */
    interface Host {
        fun evaluateJavascript(script: String)
        fun closeSplashScreen()
        fun backToApp()
        fun authFailed(message: String)

        /**
         * Answers with a JSON array literal (`[]` on denial or error), exactly once per call and in
         * call order: the web app matches results to its pending requests FIFO.
         */
        fun searchContacts(text: String, completion: (String) -> Unit)
    }

    private val appContext = context.applicationContext
    private val authClient = AuthClient()
    private val apiClient = DynamicApiClient(appContext)

    /** The document-start script: config first, then Shared/bridge/freedom-bridge.js (an asset). */
    val script: String by lazy {
        val config = JSONObject()
            .put("apiEndpoint", apiEndpoint)
            .put("platform", "Android")
        val source = appContext.assets.open(SCRIPT_ASSET).bufferedReader().use { it.readText() }
        "window.__FREEDOM_NATIVE_CONFIG__ = $config;\n$source"
    }

    /** A message on the freedomLog channel: `{ message, level, timestamp }`. */
    fun onLogMessage(raw: String?) {
        val data = parseObject(raw) ?: return
        val text = data.stringOrNull("message") ?: return
        Console.log("[WebView] $text", LogType.fromLevel(data.stringOrNull("level")))
    }

    /** A message on the freedomNative channel: `{ action, ... }`. */
    fun onNativeMessage(raw: String?) {
        val data = parseObject(raw) ?: return
        when (val action = data.stringOrNull("action")) {
            "backToApp" -> host.backToApp()
            "closeSplashScreen" -> {
                Console.log("Web app requested splash screen close")
                host.closeSplashScreen()
            }
            "fetchToken" -> fetchToken(data)
            "dynamicApi" -> dynamicApi(data)
            "searchContacts" -> {
                val text = data.stringOrNull("text").orEmpty()
                // A JSON array literal, passed to JS as-is (not as a string).
                host.searchContacts(text) { json ->
                    host.evaluateJavascript(
                        "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.onContactsResult==='function'){ window.FreedomWebApp.onContactsResult($json); } })();"
                    )
                }
            }
            else -> Console.log("Unknown bridge action: $action", LogType.WARNING)
        }
    }

    private fun fetchToken(data: JSONObject) {
        val id = data.stringOrNull("id") ?: UUID.randomUUID().toString()
        val endpoint = data.stringOrNull("endpoint")?.takeIf { it.isNotEmpty() } ?: apiEndpoint
        val headers = data.stringMap("headers")
        scope.launch {
            authClient.fetchToken(credentials, endpoint, headers)
                .onSuccess { token -> host.evaluateJavascript(nativeFetchCall("resolve", id, token)) }
                .onFailure { error ->
                    val message = error.message ?: "Native fetch failed"
                    host.evaluateJavascript(nativeFetchCall("reject", id, message))
                    // Auth failed or timed out: don't leave the user stuck behind the splash.
                    Console.log("❌ Auth failed: $message — hiding splash", LogType.ERROR)
                    host.authFailed(message)
                }
        }
    }

    private fun dynamicApi(data: JSONObject) {
        val method = data.stringOrNull("method") ?: "GET"
        val url = data.stringOrNull("url")?.takeIf { it.isNotEmpty() } ?: return
        val headers = data.stringMap("headers")
        val postData = data.stringOrNull("postData")
        scope.launch {
            val text = apiClient.call(method, url, headers, postData)
                .getOrElse { "ERROR: ${it.message}" }
            host.evaluateJavascript(
                "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.dynamicApiResult==='function'){ window.FreedomWebApp.dynamicApiResult(${jsString(text)}); } })();"
            )
        }
    }

    private fun nativeFetchCall(function: String, id: String, value: String): String =
        "(function(){ var nf=window.__FREEDOM_NATIVE_FETCH_INTERNAL__; if(nf){ nf.$function(${jsString(id)}, ${jsString(value)}); } })();"

    companion object {
        const val CHANNEL_NATIVE = "freedomNative"
        const val CHANNEL_LOG = "freedomLog"
        private const val SCRIPT_ASSET = "freedom-bridge.js"
    }
}
