package com.freedomsimulator.android.bridge

/**
 * The inline mocks of FreedomBridge.nativeDynamicApi on iOS, checked after the bundled fixtures
 * miss and before the network. Matched by URL substring, in this order: note that any URL
 * containing "card" gets the cards list, as on iOS.
 */
internal object FallbackMocks {

    data class Mock(val label: String, val urlPart: String, val body: String)

    fun match(url: String): Mock? {
        val lower = url.lowercase()
        return all.firstOrNull { lower.contains(it.urlPart) }
    }

    private val all = listOf(
        Mock(
            label = "cards data",
            urlPart = "card",
            body = """
                [
                  {
                    "id": 985684533,
                    "depId": 3,
                    "cardNumber": "4002********1382",
                    "idn": "000100000000000000000001083098",
                    "balance": 16825.21,
                    "icon": "https://betamy.bankffin.kz/static/images/cards/design/F2.png",
                    "productName": "Super Card",
                    "accounts": [
                      { "id": 47058710, "depId": 3, "iban": "KZ05551B529818671KZT", "balance": 15625.31, "currency": "KZT" },
                      { "id": 47058777, "depId": 3, "iban": "KZ38551B529674232USD", "balance": 0, "currency": "USD" },
                      { "id": 47058835, "depId": 3, "iban": "KZ24551B529672076EUR", "balance": 0, "currency": "EUR" },
                      { "id": 47058898, "depId": 3, "iban": "KZ92551B529671506RUB", "balance": 0, "currency": "RUB" },
                      { "id": 47058970, "depId": 3, "iban": "KZ06551B529566255CNY", "balance": 0, "currency": "CNY" },
                      { "id": 47059026, "depId": 3, "iban": "KZ68551B529563567TRY", "balance": 0, "currency": "TRY" },
                      { "id": 47059067, "depId": 3, "iban": "KZ46551B529563116AED", "balance": 0, "currency": "AED" }
                    ]
                  }
                ]
            """.trimIndent(),
        ),
        Mock(
            label = "phone search data",
            urlPart = "money-transfer/phone/search",
            body = """
                {
                  "shortName": "Муратали И.",
                  "icon": "https://betamy.bankffin.kz/static/icons/banks/KSNVKZKA.png"
                }
            """.trimIndent(),
        ),
        Mock(
            label = "digital documents data",
            urlPart = "egov/digital-documents",
            body = """
                {
                  "type": "DOCUMENTS",
                  "blockName": "Мои документы",
                  "documents": [
                    {
                      "documentType": "IdentityCard",
                      "name": "Удостоверение личности",
                      "documentNumber": "047013347",
                      "documentUrl": "IdentityCard-18e13e5a-bf6f-4367-b5aa-f142f402b839",
                      "fileId": "https://betamy.bankffin.kz/file/file/d5e79379-e9f5-461b-b971-5b23c8b2f9e1",
                      "urlIcon": "https://betamy.bankffin.kz/static/images/digit-docs/IdentityCard.png",
                      "isExpired": false
                    },
                    {
                      "documentType": "Passport",
                      "name": "Паспорт гражданина РК",
                      "documentNumber": "N13350792",
                      "documentUrl": "Passport-e1e3fdc0-5aa3-45c1-9e41-519b8b27d73f",
                      "fileId": "https://betamy.bankffin.kz/file/file/8ee67f33-3ae8-4cab-a4cd-b24976d4aa58",
                      "urlIcon": "https://betamy.bankffin.kz/static/images/digit-docs/Passport.png",
                      "isExpired": false
                    }
                  ]
                }
            """.trimIndent(),
        ),
        Mock(
            label = "mobile payment provider data",
            urlPart = "payment/mobile",
            body = """
                {
                  "providerId": 431,
                  "alias": "Tele2",
                  "minAmount": 100,
                  "maxAmount": 50000,
                  "icon": "https://betamy.bankffin.kz/static/icons/payments/providers/40px/431.png"
                }
            """.trimIndent(),
        ),
    )
}
