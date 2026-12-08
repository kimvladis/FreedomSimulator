package com.freedomsimulator.android.bridge

import android.os.SystemClock
import com.freedomsimulator.android.auth.LoginCredentials
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.CacheControl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/**
 * Native token fetch behind `FreedomApp.authorize()`: POST the account's `{ login, password }`
 * to hermes `/api/auth/login` (FAIA-1865). Port of FreedomBridge.nativeFetchToken on iOS.
 */
internal class AuthClient {

    suspend fun fetchToken(
        credentials: LoginCredentials,
        endpoint: String,
        overrideHeaders: Map<String, String>,
    ): Result<String> = withContext(Dispatchers.IO) {
        try {
            Result.success(fetch(credentials, endpoint, overrideHeaders))
        } catch (e: BridgeError) {
            fail(e.message.orEmpty())
        } catch (e: IOException) {
            fail(e.message ?: e.javaClass.simpleName)
        } catch (e: IllegalArgumentException) {
            // OkHttp rejects malformed header names or values.
            fail(e.message ?: "Invalid request")
        }
    }

    private fun fail(message: String): Result<String> {
        Console.log("❌ Token fetch failed: $message", LogType.ERROR)
        return Result.failure(BridgeError(message))
    }

    private fun fetch(credentials: LoginCredentials, endpoint: String, overrideHeaders: Map<String, String>): String {
        val url = endpoint.toHttpUrlOrNull() ?: throw BridgeError("Invalid endpoint URL")
        if (!credentials.isComplete) {
            throw BridgeError("Missing login or password (fill them in on the main screen)")
        }

        // Overrides win (the page sends Accept); empty values are ignored.
        val headers = linkedMapOf("Accept" to "application/json", "Content-Type" to "application/json")
        overrideHeaders.filterValues { it.isNotEmpty() }.forEach { (name, value) -> headers[name] = value }

        val login = credentials.login.trim()
        val body = credentials.requestBody().toString()
            .toRequestBody(headers["Content-Type"]?.toMediaTypeOrNull())
        val request = Request.Builder()
            .url(url)
            .post(body)
            .cacheControl(CacheControl.FORCE_NETWORK)
            .apply { headers.forEach { (name, value) -> header(name, value) } }
            .build()

        Console.log("🔐 Signing in as $login → $endpoint")
        val start = SystemClock.elapsedRealtime()

        return HttpClients.forUrl(url).newCall(request).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                // hermes words its refusals ("Wrong login or password…", 429 with a wait): show them.
                val message = parseObject(text)?.stringOrNull("message")
                throw BridgeError(
                    if (!message.isNullOrEmpty()) "HTTP ${response.code}: $message"
                    else "HTTP ${response.code} ${text.take(200)}"
                )
            }

            val json = parseObject(text)
            val token = if (json != null) {
                // Backend answers { success, token } or { success: false, error, error_code }.
                extractToken(json) ?: throw BridgeError(json.stringOrNull("error") ?: "No token in response")
            } else {
                // Not JSON: treat a non-empty body as the raw token.
                text.trim().ifEmpty { throw BridgeError("Empty response") }
            }

            val elapsed = SystemClock.elapsedRealtime() - start
            Console.log("✅ Signed in as $login (${elapsed}ms)", LogType.SUCCESS)
            token
        }
    }

    private fun extractToken(json: JSONObject): String? {
        fun JSONObject.token(key: String) = stringOrNull(key)?.takeIf { it.isNotEmpty() }
        return json.token("token")
            ?: json.token("access_token")
            ?: json.optJSONObject("data")?.token("token")
            ?: json.optJSONObject("result")?.token("token")
    }
}
