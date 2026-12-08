package com.freedomsimulator.android.console

import android.util.Log
import java.text.DateFormat
import java.util.Date
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

enum class LogType(val prefix: String) {
    INFO("ℹ️"), SUCCESS("✅"), ERROR("❌"), WARNING("⚠️");

    companion object {
        /** The `level` string the injected script sends on the freedomLog channel. */
        fun fromLevel(level: String?): LogType = when (level) {
            "success" -> SUCCESS
            "error" -> ERROR
            "warning" -> WARNING
            else -> INFO
        }
    }
}

data class ConsoleEntry(val id: Long, val timeMillis: Long, val type: LogType, val message: String)

/** Console level filter so errors don't drown in info lines. */
enum class ConsoleFilter(val label: String) {
    ALL("All"), WARNINGS("Warnings+"), ERRORS("Errors");

    fun includes(type: LogType): Boolean = when (this) {
        ALL -> true
        WARNINGS -> type == LogType.WARNING || type == LogType.ERROR
        ERRORS -> type == LogType.ERROR
    }
}

/**
 * The simulator's debug console. Process-wide, unlike iOS where the fullscreen WebView only
 * prints: here the bridge, the WebView and the main screen all log into the one list the main
 * screen shows. Every line also goes to logcat (tag FreedomSimulator). Safe from any thread.
 */
object Console {
    private const val TAG = "FreedomSimulator"
    private const val MAX_ENTRIES = 500

    private val nextId = AtomicLong()
    private val _entries = MutableStateFlow<List<ConsoleEntry>>(emptyList())
    val entries: StateFlow<List<ConsoleEntry>> = _entries.asStateFlow()

    fun log(message: String, type: LogType = LogType.INFO) {
        val priority = when (type) {
            LogType.ERROR -> Log.ERROR
            LogType.WARNING -> Log.WARN
            else -> Log.INFO
        }
        Log.println(priority, TAG, "${type.prefix} $message")
        val entry = ConsoleEntry(nextId.incrementAndGet(), System.currentTimeMillis(), type, message)
        _entries.update { (it + entry).takeLast(MAX_ENTRIES) }
    }

    fun clear() {
        _entries.value = emptyList()
    }

    fun timeString(timeMillis: Long): String =
        DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date(timeMillis))

    fun plainText(filter: ConsoleFilter): String =
        _entries.value
            .filter { filter.includes(it.type) }
            .joinToString("\n") { "[${timeString(it.timeMillis)}] ${it.type.prefix} ${it.message}" }
}
