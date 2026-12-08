package com.freedomsimulator.android.bridge

import android.content.res.AssetManager
import java.math.BigDecimal
import kotlin.math.abs
import kotlin.math.floor
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.json.JSONTokener

/**
 * Serves the QA mock fixtures (FreedomSimulator-iOS/Mocks/\*.json, shared with the iOS app via
 * the Gradle assets source set) for dynamic API calls. Port of MockResponseStore.swift.
 *
 * **File naming**: `<method>.<path.segments>.json`, dots map to path separators (hyphens stay):
 * `post.money-transfer.phone.search.json` → POST `/money-transfer/phone/search`.
 *
 * **Content**: one `{ req, res }` object or an array of them. Each entry may carry an `iteration`
 * (the observed Nth call) and a `req` (`url` / `headers` / `body`). `res` is a JSON body or a QA
 * note (a status string, `{ "error": … }`), and only real bodies are served. A request with no
 * serveable mock returns null so the caller falls through to the network.
 *
 * When several entries could serve a request, the best match wins by: how many of the entry's
 * `req.body` values appear in the request body, then whether `iteration` equals the current call
 * count, then the highest iteration, then file order.
 */
class MockResponseStore private constructor(private val definitions: List<Definition>) {

    data class Match(
        /** The mock path that matched (for logging), e.g. `/card/card/bank`. */
        val path: String,
        /** The `res` payload serialized as JSON. */
        val body: String,
    )

    private class Entry(val iteration: Int, val bodyValues: List<String>, val body: String?, val order: Int)

    private class Definition(val method: String, val path: String, val entries: List<Entry>)

    private val callCounts = HashMap<String, Int>()

    val endpointCount: Int get() = definitions.size

    /** The best serveable mock for the request, or null to fall through. */
    fun response(method: String, url: String, postData: String?): Match? {
        val haystack = url.lowercase()
        val wantMethod = method.uppercase()

        // Most specific (longest) path whose method matches and whose path the URL contains.
        val definition = definitions
            .filter { it.method == wantMethod && haystack.contains(it.path.lowercase()) }
            .maxByOrNull { it.path.length }
            ?: return null

        val serveable = definition.entries.filter { it.body != null }
        if (serveable.isEmpty()) return null

        val call = bumpCallCount("${definition.method} ${definition.path}")
        val body = postData.orEmpty()

        val best = serveable.maxWithOrNull(
            compareBy<Entry>(
                { entry -> entry.bodyValues.count { body.contains(it) } },
                { entry -> if (entry.iteration == call) 1 else 0 },
                { entry -> entry.iteration },
                { entry -> entry.order },
            )
        ) ?: return null

        return Match(definition.path, best.body ?: return null)
    }

    @Synchronized
    private fun bumpCallCount(key: String): Int {
        val next = (callCounts[key] ?: 0) + 1
        callCounts[key] = next
        return next
    }

    companion object {
        /** HTTP methods that can begin a mock filename; also filters out unrelated assets. */
        private val METHODS = setOf("GET", "POST", "PUT", "DELETE", "PATCH")

        @Volatile
        private var shared: MockResponseStore? = null

        /** Process-wide store, so call counts survive relaunching the mini-app (as on iOS). Blocking. */
        fun shared(assets: AssetManager, onWarning: (String) -> Unit = {}): MockResponseStore =
            shared ?: synchronized(this) {
                shared ?: fromAssets(assets, onWarning).also { shared = it }
            }

        fun fromAssets(assets: AssetManager, onWarning: (String) -> Unit = {}): MockResponseStore {
            val files = assets.list("").orEmpty()
                .filter { isMockFileName(it) }
                .associateWith { name -> assets.open(name).bufferedReader().use { it.readText() } }
            return fromFiles(files, onWarning)
        }

        /** Builds a store from `fileName → JSON text`. */
        fun fromFiles(files: Map<String, String>, onWarning: (String) -> Unit = {}): MockResponseStore =
            MockResponseStore(
                files.entries
                    .sortedBy { it.key }
                    .mapNotNull { (name, text) -> parse(name, text, onWarning) }
            )

        internal fun isMockFileName(name: String): Boolean =
            name.endsWith(".json") && name.substringBefore('.').uppercase() in METHODS

        private fun parse(fileName: String, text: String, onWarning: (String) -> Unit): Definition? {
            val root = try {
                JSONTokener(text).nextValue()
            } catch (e: JSONException) {
                onWarning("🎭 MockResponseStore: failed to parse $fileName")
                return null
            }

            // Filename → method + path, e.g. "post.money-transfer.phone.search".
            val tokens = fileName.removeSuffix(".json").split('.')
            if (tokens.size < 2) return null
            val method = tokens.first().uppercase()
            val path = "/" + tokens.drop(1).joinToString("/")

            val rawEntries: List<Any?> = when (root) {
                is JSONArray -> List(root.length()) { root.opt(it) }
                else -> listOf(root)
            }
            val entries = rawEntries.mapIndexedNotNull { index, raw ->
                val dict = raw as? JSONObject ?: return@mapIndexedNotNull null
                val iteration = (dict.opt("iteration") as? Number)?.toInt() ?: (index + 1)
                val requestBody = dict.optJSONObject("req")?.optJSONObject("body")
                Entry(
                    iteration = iteration,
                    bodyValues = requestBody?.let { scalarStrings(it) }.orEmpty(),
                    body = serializedBody(dict.opt("res")),
                    order = index,
                )
            }
            return if (entries.isEmpty()) null else Definition(method, path, entries)
        }

        /**
         * `res` as JSON text, but only when it is a usable payload: an array, or an object that
         * isn't an `{ "error": … }` QA descriptor. Status strings and descriptors return null.
         */
        private fun serializedBody(res: Any?): String? = when (res) {
            is JSONArray -> res.toString()
            is JSONObject -> if (res.has("error")) null else res.toString()
            else -> null
        }

        /** The scalar (string/number) values of a `req.body`, used to tell entries apart by payload. */
        internal fun scalarStrings(value: Any?): List<String> = when (value) {
            is JSONObject -> value.keys().asSequence().flatMap { scalarStrings(value.opt(it)) }.toList()
            is JSONArray -> List(value.length()) { value.opt(it) }.flatMap { scalarStrings(it) }
            is String -> listOf(value)
            is Boolean -> emptyList() // too generic to match on
            is Number -> listOf(numberString(value))
            else -> emptyList()
        }

        /** Like NSNumber.stringValue: whole numbers without a fraction ("100", not "100.0"). */
        private fun numberString(number: Number): String = when (number) {
            is Int, is Long, is Short, is Byte -> number.toString()
            is BigDecimal -> number.stripTrailingZeros().toPlainString()
            else -> {
                val d = number.toDouble()
                if (d.isFinite() && d == floor(d) && abs(d) < 1e15) d.toLong().toString() else number.toString()
            }
        }
    }
}
