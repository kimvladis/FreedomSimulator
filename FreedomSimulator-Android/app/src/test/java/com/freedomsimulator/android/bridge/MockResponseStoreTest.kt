package com.freedomsimulator.android.bridge

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MockResponseStoreTest {

    private fun store(vararg files: Pair<String, String>) = MockResponseStore.fromFiles(files.toMap())

    @Test
    fun `file name maps to method and path`() {
        val store = store("post.money-transfer.phone.search.json" to """{ "res": { "shortName": "A." } }""")

        val match = store.response("POST", "https://api.example/money-transfer/phone/search", null)

        assertEquals("/money-transfer/phone/search", match?.path)
        assertEquals("A.", JSONObject(match!!.body).getString("shortName"))
        assertNull(store.response("GET", "https://api.example/money-transfer/phone/search", null))
        assertNull(store.response("POST", "https://api.example/money-transfer/phone", null))
    }

    @Test
    fun `longest matching path wins`() {
        val store = store(
            "post.card.json" to """{ "res": { "which": "card" } }""",
            "post.card.details.json" to """{ "res": { "which": "details" } }""",
        )

        val match = store.response("POST", "https://api.example/card/details?id=1", null)

        assertEquals("details", JSONObject(match!!.body).getString("which"))
    }

    @Test
    fun `status strings and error descriptors are never served`() {
        val store = store(
            "get.card.card.bank.json" to """[ { "res": "404 Not Found" }, { "res": { "error": "boom" } } ]""",
        )

        assertNull(store.response("GET", "https://api.example/card/card/bank", null))
    }

    @Test
    fun `entry whose request body values match is preferred`() {
        val store = store(
            "post.payment.mobile.json" to """
                [
                  { "req": { "body": { "phone": "7011111111" } }, "res": { "alias": "Beeline" } },
                  { "req": { "body": { "phone": "7072222222" } }, "res": { "alias": "Tele2" } }
                ]
            """.trimIndent(),
        )

        val tele2 = store.response("POST", "https://api.example/payment/mobile", """{"phone":"7072222222"}""")
        val beeline = store.response("POST", "https://api.example/payment/mobile", """{"phone":"7011111111"}""")

        assertEquals("Tele2", JSONObject(tele2!!.body).getString("alias"))
        assertEquals("Beeline", JSONObject(beeline!!.body).getString("alias"))
    }

    @Test
    fun `iteration follows the call count, then the highest iteration`() {
        val store = store(
            "get.money-transfer.exchange-rates.json" to """
                [
                  { "iteration": 1, "res": { "n": 1 } },
                  { "iteration": 2, "res": { "n": 2 } }
                ]
            """.trimIndent(),
        )
        val url = "https://api.example/money-transfer/exchange-rates"

        val calls = List(3) { JSONObject(store.response("GET", url, null)!!.body).getInt("n") }

        assertEquals(listOf(1, 2, 2), calls)
    }

    @Test
    fun `array bodies are served`() {
        val store = store("get.card.v2.card.limit-options.json" to """{ "res": [ { "id": 1 } ] }""")

        val match = store.response("GET", "https://api.example/card/v2/card/limit-options", null)

        assertEquals(1, JSONArray(match!!.body).length())
    }

    @Test
    fun `only method-prefixed json files are mocks`() {
        assertTrue(MockResponseStore.isMockFileName("post.card.json"))
        assertTrue(MockResponseStore.isMockFileName("delete.card.setting.json"))
        assertFalse(MockResponseStore.isMockFileName("freedom-bridge.js"))
        assertFalse(MockResponseStore.isMockFileName("config.json"))
    }

    @Test
    fun `every shared iOS fixture parses`() {
        // Unit tests run from the app module; the fixtures are the iOS app's Mocks folder.
        val dir = java.io.File("../../FreedomSimulator-iOS/Mocks")
        val files = dir.listFiles { f -> MockResponseStore.isMockFileName(f.name) }.orEmpty()
        val warnings = mutableListOf<String>()

        val store = MockResponseStore.fromFiles(files.associate { it.name to it.readText() }) { warnings += it }

        assertTrue("no fixtures found in ${dir.absolutePath}", files.isNotEmpty())
        assertEquals(emptyList<String>(), warnings)
        assertEquals(files.size, store.endpointCount)
    }

    @Test
    fun `whole numbers in request bodies match without a fraction`() {
        val values = MockResponseStore.scalarStrings(JSONObject("""{ "amount": 100, "rate": 1.5, "ok": true, "to": ["x"] }"""))

        assertEquals(setOf("100", "1.5", "x"), values.toSet())
    }
}
