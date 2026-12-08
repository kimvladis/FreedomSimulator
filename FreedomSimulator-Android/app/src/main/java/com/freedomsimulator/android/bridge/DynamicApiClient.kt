package com.freedomsimulator.android.bridge

import android.content.Context
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import java.io.IOException
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.CacheControl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * `FreedomApp.dynamicApi(method, url, headers, postData)`: bundled fixtures first, then the
 * inline fallback mocks, then the network. Port of FreedomBridge.nativeDynamicApi on iOS.
 */
internal class DynamicApiClient(context: Context) {
    private val appContext = context.applicationContext

    suspend fun call(method: String, url: String, headers: Map<String, String>, postData: String?): Result<String> {
        val mocks = withContext(Dispatchers.IO) {
            MockResponseStore.shared(appContext.assets) { Console.log(it, LogType.WARNING) }
        }
        mocks.response(method, url, postData)?.let { match ->
            Console.log("🎭 Returning bundled mock for ${match.path}")
            delay(MOCK_DELAY_MS)
            return Result.success(match.body)
        }
        FallbackMocks.match(url)?.let { mock ->
            Console.log("🎭 Returning mock ${mock.label}")
            delay(MOCK_DELAY_MS)
            return Result.success(mock.body)
        }
        return withContext(Dispatchers.IO) { network(method, url, headers, postData) }
    }

    private fun network(method: String, url: String, headers: Map<String, String>, postData: String?): Result<String> {
        val httpUrl = url.toHttpUrlOrNull() ?: return Result.failure(BridgeError("Invalid URL"))
        val verb = method.uppercase(Locale.ROOT)
        Console.log("🔎 dynamicApi: $verb $url")

        return try {
            val builder = Request.Builder().url(httpUrl).cacheControl(CacheControl.FORCE_NETWORK)
            if (headers.isEmpty()) builder.header("Accept", "*/*")
            headers.forEach { (name, value) -> builder.header(name, value) }
            builder.method(verb, requestBody(verb, headers, postData))

            HttpClients.forUrl(httpUrl).newCall(builder.build()).execute().use { response ->
                val text = response.body?.string().orEmpty()
                if (!response.isSuccessful) {
                    Console.log("dynamicApi HTTP ${response.code} for $verb $url", LogType.WARNING)
                    Result.failure(BridgeError("HTTP ${response.code}"))
                } else {
                    Console.log("✅ dynamicApi success for $verb $url", LogType.SUCCESS)
                    Result.success(text)
                }
            }
        } catch (e: IOException) {
            Console.log("dynamicApi error: ${e.message}", LogType.ERROR)
            Result.failure(e)
        } catch (e: IllegalArgumentException) {
            // Malformed header, or a method OkHttp refuses.
            Console.log("dynamicApi error: ${e.message}", LogType.ERROR)
            Result.failure(e)
        }
    }

    /** OkHttp refuses a body on GET/HEAD and requires one on POST/PUT/PATCH. */
    private fun requestBody(verb: String, headers: Map<String, String>, postData: String?): RequestBody? {
        if (verb == "GET" || verb == "HEAD") return null
        val contentType = headers.entries.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value
            ?: "application/json; charset=utf-8"
        return postData?.toRequestBody(contentType.toMediaTypeOrNull())
            ?: if (verb in BODY_REQUIRED) ByteArray(0).toRequestBody(null) else null
    }

    private companion object {
        const val MOCK_DELAY_MS = 300L
        val BODY_REQUIRED = setOf("POST", "PUT", "PATCH", "PROPPATCH", "REPORT")
    }
}
