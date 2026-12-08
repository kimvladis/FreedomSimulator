package com.freedomsimulator.android.bridge

import org.json.JSONException
import org.json.JSONObject
import org.json.JSONTokener

/** A failure whose message is shown to the web app and the console as-is. */
class BridgeError(message: String) : Exception(message)

internal fun parseObject(text: String?): JSONObject? {
    if (text.isNullOrEmpty()) return null
    return try {
        JSONTokener(text).nextValue() as? JSONObject
    } catch (e: JSONException) {
        null
    }
}

/** The value only if it is a JSON string, like Swift's `as? String` (no coercion of numbers or null). */
internal fun JSONObject.stringOrNull(key: String): String? = opt(key) as? String

/** The string-valued entries of a nested object; other values are dropped. */
internal fun JSONObject.stringMap(key: String): Map<String, String> {
    val obj = optJSONObject(key) ?: return emptyMap()
    return obj.keys().asSequence()
        .mapNotNull { name -> (obj.opt(name) as? String)?.let { name to it } }
        .toMap()
}

/** A JS string literal (quotes included) safe to splice into evaluateJavascript source. */
internal fun jsString(value: String): String = JSONObject.quote(value)
