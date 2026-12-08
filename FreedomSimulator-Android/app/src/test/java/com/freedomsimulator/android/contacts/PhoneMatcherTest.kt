package com.freedomsimulator.android.contacts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneMatcherTest {

    @Test
    fun `digits keep only ASCII digits`() {
        assertEquals("77011234567", PhoneMatcher.digits("+7 (701) 123-45-67"))
    }

    @Test
    fun `a leading 8 on an 11-digit number is the trunk prefix`() {
        assertEquals("77011234567", PhoneMatcher.normalizedPhoneDigits("8 701 123 45 67"))
        assertEquals("87011234", PhoneMatcher.normalizedPhoneDigits("8701 1234")) // not 11 digits
    }

    @Test
    fun `query digits match anywhere in the number`() {
        assertTrue(PhoneMatcher.matches("+7 701 123 45 67", "1234"))
        assertTrue(PhoneMatcher.matches("8 701 123 45 67", "7701"))
    }

    @Test
    fun `a query starting with 8 also matches as +7 from the start`() {
        assertTrue(PhoneMatcher.matches("+7 701 123 45 67", "8701"))
        assertFalse(PhoneMatcher.matches("+7 701 123 45 67", "8123"))
    }

    @Test
    fun `fold ignores case and diacritics`() {
        assertEquals("muller", ContactsSearch.fold("Müller"))
        assertEquals("иван", ContactsSearch.fold("ИВАН"))
    }
}
