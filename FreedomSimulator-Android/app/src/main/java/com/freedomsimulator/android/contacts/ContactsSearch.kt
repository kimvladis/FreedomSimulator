package com.freedomsimulator.android.contacts

import android.content.Context
import android.provider.ContactsContract.CommonDataKinds.Nickname
import android.provider.ContactsContract.CommonDataKinds.Organization
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.ContactsContract.Data
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import java.text.Normalizer
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/**
 * Backs `window.FreedomApp.searchContacts(text)` with the device address book. Port of
 * ContactsSearchService.swift; the caller holds READ_CONTACTS and runs this off the main thread.
 *
 * Contract (ai-front `FreedomAppService.searchContacts`): the web app waits for
 * `FreedomWebApp.onContactsResult([{ id, name, phone }, ...])`.
 *
 * A contact matches when every whitespace-separated term of the query occurs in its name,
 * nickname or organization (case- and diacritic-insensitive), or when the query's digits occur
 * in one of its phone numbers. Each phone number becomes its own entry.
 */
class ContactsSearch(context: Context) {

    data class Contact(val id: String, val name: String, val phone: String)

    private val resolver = context.applicationContext.contentResolver

    /** Blocking. Returns an empty list on any failure (and logs it). */
    fun search(text: String): List<Contact> {
        val query = text.trim()
        val terms = query.split(WHITESPACE).filter { it.isNotEmpty() }.map { fold(it) }
        val queryDigits = PhoneMatcher.digits(query)
        val searchByPhone = queryDigits.length >= MIN_PHONE_DIGITS

        return try {
            val extras = nicknamesAndOrganizations()
            val results = mutableListOf<Contact>()
            val phoneIndex = HashMap<Long, Int>()
            val seen = HashSet<String>()

            resolver.query(
                Phone.CONTENT_URI,
                arrayOf(Phone.CONTACT_ID, Phone.DISPLAY_NAME_PRIMARY, Phone.NUMBER),
                null,
                null,
                "${Phone.DISPLAY_NAME_PRIMARY} COLLATE LOCALIZED ASC",
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndexOrThrow(Phone.CONTACT_ID)
                val nameColumn = cursor.getColumnIndexOrThrow(Phone.DISPLAY_NAME_PRIMARY)
                val numberColumn = cursor.getColumnIndexOrThrow(Phone.NUMBER)

                while (cursor.moveToNext() && results.size < MAX_RESULTS) {
                    val contactId = cursor.getLong(idColumn)
                    val phone = cursor.getString(numberColumn)?.takeIf { it.isNotBlank() } ?: continue
                    // The same number often comes from several accounts (Google, WhatsApp…).
                    if (!seen.add("$contactId:${PhoneMatcher.normalizedPhoneDigits(phone)}")) continue

                    val index = phoneIndex[contactId] ?: 0
                    phoneIndex[contactId] = index + 1

                    val name = cursor.getString(nameColumn)?.takeIf { it.isNotBlank() } ?: phone
                    val haystack = fold("$name ${extras[contactId].orEmpty()}")
                    val nameMatches = terms.all { haystack.contains(it) }
                    if (!nameMatches && !(searchByPhone && PhoneMatcher.matches(phone, queryDigits))) continue

                    val id = if (index == 0) "$contactId" else "$contactId-$index"
                    results += Contact(id, name, phone)
                }
            }

            Console.log("📇 searchContacts(\"$query\") → ${results.size} result(s)")
            results
        } catch (e: SecurityException) {
            Console.log("📇 Contacts access denied — allow it in Settings › Apps › Permissions", LogType.WARNING)
            emptyList()
        } catch (e: Exception) {
            Console.log("📇 Contacts fetch failed: ${e.message}", LogType.ERROR)
            emptyList()
        }
    }

    /** contactId → "nickname organization", searched together with the name like on iOS. */
    private fun nicknamesAndOrganizations(): Map<Long, String> {
        val extras = HashMap<Long, String>()
        resolver.query(
            Data.CONTENT_URI,
            arrayOf(Data.CONTACT_ID, Data.DATA1), // Nickname.NAME and Organization.COMPANY are DATA1
            "${Data.MIMETYPE} IN (?, ?)",
            arrayOf(Nickname.CONTENT_ITEM_TYPE, Organization.CONTENT_ITEM_TYPE),
            null,
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                val value = cursor.getString(1)?.takeIf { it.isNotBlank() } ?: continue
                val id = cursor.getLong(0)
                extras[id] = extras[id]?.let { "$it $value" } ?: value
            }
        }
        return extras
    }

    companion object {
        // An empty query matches everyone: cap the payload instead of dumping the address book.
        private const val MAX_RESULTS = 50
        // Fewer digits than this match too many numbers to be a meaningful phone search.
        private const val MIN_PHONE_DIGITS = 3

        private val WHITESPACE = Regex("\\s+")
        private val COMBINING_MARKS = Regex("\\p{Mn}+")

        /** Case- and diacritic-insensitive form for matching. */
        internal fun fold(text: String): String =
            Normalizer.normalize(text, Normalizer.Form.NFD)
                .replace(COMBINING_MARKS, "")
                .lowercase(Locale.ROOT)

        fun toJson(contacts: List<Contact>): String =
            JSONArray(contacts.map { JSONObject().put("id", it.id).put("name", it.name).put("phone", it.phone) }).toString()
    }
}

/** Phone matching, kept free of Android types so it is unit-tested on the JVM. */
object PhoneMatcher {
    fun digits(text: String): String = text.filter { it in '0'..'9' }

    /**
     * "8 701 …" and "+7 701 …" are the same number: a leading 8 is the domestic trunk prefix and
     * is normalized to country code 7 on both sides. In the query an 8 is only a trunk prefix at
     * the very start, so the normalized query must match from the start; the raw query may match
     * anywhere.
     */
    fun matches(phone: String, queryDigits: String): Boolean {
        val phoneDigits = normalizedPhoneDigits(phone)
        if (phoneDigits.contains(queryDigits)) return true
        if (!queryDigits.startsWith("8")) return false
        return phoneDigits.startsWith("7" + queryDigits.drop(1))
    }

    fun normalizedPhoneDigits(phone: String): String {
        val d = digits(phone)
        return if (d.length == 11 && d.startsWith("8")) "7" + d.drop(1) else d
    }
}
