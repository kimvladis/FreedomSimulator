package com.freedomsimulator.android.web

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FileChooserTest {

    @Test
    fun `no accept attribute allows images`() {
        assertTrue(FileChooser.acceptsImages(emptyList()))
        assertTrue(FileChooser.acceptsImages(listOf("")))
    }

    @Test
    fun `image types and extensions allow the camera`() {
        assertTrue(FileChooser.acceptsImages(listOf("image/*")))
        assertTrue(FileChooser.acceptsImages(listOf("application/pdf, image/png")))
        assertTrue(FileChooser.acceptsImages(listOf(".JPG")))
        assertTrue(FileChooser.acceptsImages(listOf("*/*")))
    }

    @Test
    fun `other types don't`() {
        assertFalse(FileChooser.acceptsImages(listOf("application/pdf")))
        assertFalse(FileChooser.acceptsImages(listOf(".pdf", "text/csv")))
    }
}
