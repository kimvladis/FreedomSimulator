package com.freedomsimulator.android.web

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import java.io.File
import java.io.IOException
import java.util.Locale

/**
 * `<input type="file">` for the WebView, close to what WKWebView offers on iOS: when the input
 * accepts images and a camera is available, "Take photo" or "Choose files"; with the `capture`
 * attribute, straight to the camera; otherwise the system file picker (several files with
 * `multiple`). Every [show] that returns true answers its callback exactly once.
 *
 * Construct it while the activity is being created (it registers activity-result launchers).
 */
internal class FileChooser(private val activity: ComponentActivity) {

    private var callback: ValueCallback<Array<Uri>>? = null
    private var photoUri: Uri? = null

    private val takePicture = activity.registerForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val uri = photoUri
        deliver(if (saved && uri != null) arrayOf(uri) else null)
    }

    private val pickFiles = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        deliver(if (result.resultCode == Activity.RESULT_OK) selectedUris(result.data) else null)
    }

    /** Same contract as WebChromeClient.onShowFileChooser: false means "not handled, callback untouched". */
    fun show(filePathCallback: ValueCallback<Array<Uri>>, params: WebChromeClient.FileChooserParams): Boolean {
        cancel()
        val multiple = params.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE
        val picker = params.createIntent().apply { if (multiple) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true) }
        val camera = acceptsImages(params.acceptTypes.toList()) && cameraUsable()

        callback = filePathCallback
        when {
            camera && params.isCaptureEnabled -> launchCamera()
            camera -> AlertDialog.Builder(activity)
                .setItems(arrayOf("Take photo", if (multiple) "Choose files" else "Choose file")) { _, which ->
                    if (which == 0) launchCamera() else if (!launchPicker(picker)) deliver(null)
                }
                .setOnCancelListener { deliver(null) }
                .show()
            else -> if (!launchPicker(picker)) {
                callback = null
                return false
            }
        }
        return true
    }

    /** Answers a pending chooser with "nothing selected", e.g. when the WebView goes away. */
    fun cancel() {
        deliver(null)
    }

    /** Photos from earlier sessions; the current one's may still be read by the page. */
    fun clearCapturedPhotos() {
        photoDir().listFiles()?.forEach { it.delete() }
    }

    private fun launchPicker(intent: Intent): Boolean = try {
        pickFiles.launch(intent)
        true
    } catch (e: ActivityNotFoundException) {
        Console.log("No app can pick files", LogType.WARNING)
        false
    }

    private fun launchCamera() {
        val uri = try {
            val file = File.createTempFile("photo_", ".jpg", photoDir().apply { mkdirs() })
            FileProvider.getUriForFile(activity, "${activity.packageName}.files", file)
        } catch (e: IOException) {
            Console.log("📷 Can't create a photo file: ${e.message}", LogType.ERROR)
            deliver(null)
            return
        }
        photoUri = uri
        try {
            takePicture.launch(uri)
        } catch (e: ActivityNotFoundException) {
            Console.log("📷 No camera app", LogType.WARNING)
            deliver(null)
        }
    }

    private fun deliver(uris: Array<Uri>?) {
        val pending = callback ?: return
        callback = null
        photoUri = null
        pending.onReceiveValue(uris)
    }

    private fun cameraUsable(): Boolean =
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) &&
            ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    private fun photoDir() = File(activity.cacheDir, PHOTO_DIR)

    companion object {
        /** Must match res/xml/file_paths.xml. */
        private const val PHOTO_DIR = "camera"

        private val IMAGE_EXTENSIONS = setOf(".jpg", ".jpeg", ".png", ".gif", ".heic", ".heif", ".webp", ".bmp")

        /** Whether an input's `accept` allows images; no `accept` at all allows anything. */
        internal fun acceptsImages(acceptTypes: List<String?>): Boolean {
            val tokens = acceptTypes
                .flatMap { it.orEmpty().split(',') }
                .map { it.trim().lowercase(Locale.ROOT) }
                .filter { it.isNotEmpty() }
            if (tokens.isEmpty()) return true
            return tokens.any { it.startsWith("image/") || it == "*/*" || it in IMAGE_EXTENSIONS }
        }

        /** Every file the picker returned: several in ClipData, or a single data URI. */
        internal fun selectedUris(data: Intent?): Array<Uri>? {
            data ?: return null
            val clip = data.clipData
            if (clip != null && clip.itemCount > 0) {
                return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }.toTypedArray()
            }
            return data.data?.let { arrayOf(it) }
        }
    }
}
