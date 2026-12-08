package com.freedomsimulator.android.web

import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.net.http.SslError
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.GeolocationPermissions
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.SslErrorHandler
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.addCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import com.freedomsimulator.android.AppConfig
import com.freedomsimulator.android.auth.CredentialsStore
import com.freedomsimulator.android.bridge.FreedomBridge
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.LogType
import com.freedomsimulator.android.contacts.ContactsSearch
import java.util.concurrent.Executors
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The mini-app in a fullscreen WebView with the Freedom bridge injected at document start.
 * Port of FullscreenWebViewController.swift: splash until the page calls closeSplashScreen(),
 * a close button when it doesn't (or auth / loading fails), and the native side of every
 * bridge action.
 */
class WebViewActivity : ComponentActivity(), FreedomBridge.Host {

    private lateinit var webView: WebView
    private lateinit var bridge: FreedomBridge
    private lateinit var contacts: ContactsSearch
    private var bridgeScript = ""
    private var documentStartScriptInstalled = false
    private var destroyed = false

    private var splashVisible by mutableStateOf(true)
    private var closeVisible by mutableStateOf(false)

    private val mainHandler = Handler(Looper.getMainLooper())

    // Never leave the user stuck behind the splash if the page never signals readiness.
    private val emergencyClose = Runnable {
        if (!closeVisible) {
            Console.log("🚨 Emergency close button activation after 10 seconds", LogType.WARNING)
            showCloseButton()
        }
    }

    // <input type="file">: WebView on Android needs the app to run the picker.
    private var fileCallback: ValueCallback<Array<Uri>>? = null
    private val fileChooser = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        fileCallback?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data))
        fileCallback = null
    }

    // searchContacts: one serial worker so results come back in call order (the page matches FIFO).
    private val contactsDispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val pendingContactSearches = ArrayDeque<Pair<String, (String) -> Unit>>()
    private val contactsPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) {
            Console.log("📇 Contacts access denied — allow it in Settings › Apps › Permissions", LogType.WARNING)
        }
        val queued = pendingContactSearches.toList()
        pendingContactSearches.clear()
        queued.forEach { (text, completion) -> if (granted) runContactSearch(text, completion) else completion("[]") }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )

        val url = intent.getStringExtra(EXTRA_URL)
        if (url == null) {
            finish()
            return
        }
        val endpoint = intent.getStringExtra(EXTRA_ENDPOINT) ?: AppConfig.apiEndpoint

        contacts = ContactsSearch(this)
        bridge = FreedomBridge(this, lifecycleScope, this, CredentialsStore(this).load(), endpoint)
        bridgeScript = bridge.script
        webView = createWebView()
        installBridge(url)

        onBackPressedDispatcher.addCallback(this) {
            if (webView.canGoBack()) webView.goBack() else finish()
        }

        setContent {
            WebViewScreen(
                webView = webView,
                splashVisible = splashVisible,
                closeVisible = closeVisible,
                onClose = { closeTapped() },
            )
        }

        Console.log("🚀 Splash screen displayed")
        warnIfInsecure(url)
        Console.log("🌐 Loading $url")
        webView.loadUrl(url)
        mainHandler.postDelayed(emergencyClose, EMERGENCY_CLOSE_MS)
    }

    override fun onDestroy() {
        destroyed = true
        mainHandler.removeCallbacksAndMessages(null)
        fileCallback?.onReceiveValue(null)
        fileCallback = null
        pendingContactSearches.clear()
        if (::webView.isInitialized) {
            webView.stopLoading()
            (webView.parent as? ViewGroup)?.removeView(webView)
            webView.destroy()
            Console.log("✅ WebView cleanup completed", LogType.SUCCESS)
        }
        contactsDispatcher.close()
        super.onDestroy()
    }

    // MARK: - WebView setup

    @SuppressLint("SetJavaScriptEnabled")
    private fun createWebView(): WebView {
        // Inspect the page from desktop Chrome at chrome://inspect (Safari Web Inspector on iOS).
        WebView.setWebContentsDebuggingEnabled(true)
        return WebView(this).apply {
            setBackgroundColor(Color.BLACK)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            settings.setGeolocationEnabled(true)
            settings.allowFileAccess = false
            webViewClient = SimulatorWebViewClient()
            webChromeClient = SimulatorChromeClient()
        }
    }

    /**
     * Channels and script are limited to the mini-app's origin: the bridge hands out a token,
     * so a page the WebView navigates to elsewhere must not get it.
     */
    private fun installBridge(url: String) {
        var rules = originRules(url)

        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            rules = try {
                addMessageListeners(rules)
                rules
            } catch (e: IllegalArgumentException) {
                Console.log("⚠️ Origin rule $rules rejected (${e.message}); exposing the bridge to any origin", LogType.WARNING)
                setOf("*").also { addMessageListeners(it) }
            }
        } else {
            Console.log("⚠️ WebMessageListener unsupported by this WebView; using addJavascriptInterface (any origin)", LogType.WARNING)
            webView.addJavascriptInterface(JsChannel(mainHandler) { bridge.onNativeMessage(it) }, FreedomBridge.CHANNEL_NATIVE)
            webView.addJavascriptInterface(JsChannel(mainHandler) { bridge.onLogMessage(it) }, FreedomBridge.CHANNEL_LOG)
        }

        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            try {
                WebViewCompat.addDocumentStartJavaScript(webView, bridgeScript, rules)
            } catch (e: IllegalArgumentException) {
                WebViewCompat.addDocumentStartJavaScript(webView, bridgeScript, setOf("*"))
            }
            documentStartScriptInstalled = true
        } else {
            Console.log("⚠️ Document-start scripts unsupported by this WebView; injecting on page start (can race page scripts). Update Android System WebView.", LogType.WARNING)
        }
    }

    private fun addMessageListeners(rules: Set<String>) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) return
        // Creates window.freedomNative / window.freedomLog with postMessage(string); called on the main thread.
        WebViewCompat.addWebMessageListener(webView, FreedomBridge.CHANNEL_NATIVE, rules) { _, message, _, _, _ ->
            bridge.onNativeMessage(message.data)
        }
        WebViewCompat.addWebMessageListener(webView, FreedomBridge.CHANNEL_LOG, rules) { _, message, _, _, _ ->
            bridge.onLogMessage(message.data)
        }
    }

    private fun originRules(url: String): Set<String> {
        val uri = Uri.parse(url)
        val scheme = uri.scheme?.lowercase()
        val host = uri.host
        if ((scheme != "http" && scheme != "https") || host.isNullOrEmpty()) return setOf("*")
        val port = if (uri.port != -1) ":${uri.port}" else ""
        return setOf("$scheme://$host$port")
    }

    private fun verifyBridge(view: WebView) {
        view.evaluateJavascript(BRIDGE_PROBE) { result ->
            if (destroyed) return@evaluateJavascript
            if (result == "true") {
                Console.log("✅ FreedomApp.authorize is available in page", LogType.SUCCESS)
                return@evaluateJavascript
            }
            Console.log("⚠️ FreedomApp.authorize not detected - reinjecting", LogType.WARNING)
            view.evaluateJavascript(bridgeScript, null)
            mainHandler.postDelayed({
                view.evaluateJavascript(BRIDGE_PROBE) { again ->
                    if (destroyed) return@evaluateJavascript
                    val restored = again == "true"
                    Console.log(
                        if (restored) "✅ FreedomApp.authorize restored" else "❌ Still not present",
                        if (restored) LogType.SUCCESS else LogType.ERROR,
                    )
                    if (!restored) {
                        mainHandler.postDelayed({
                            Console.log("Auto-hiding splash screen due to setup issues")
                            hideSplash()
                            showCloseButton()
                        }, 2_000)
                    }
                }
            }, 500)
        }
    }

    // MARK: - Splash and close button

    private fun hideSplash() {
        if (!splashVisible) return
        Console.log("🎯 Hiding splash screen")
        splashVisible = false
    }

    private fun showCloseButton() {
        if (closeVisible) return
        Console.log("👆 Showing close button (web app didn't control splash)")
        closeVisible = true
    }

    private fun closeTapped() {
        Console.log("🔙 User tapped close button")
        finish()
    }

    private fun warnIfInsecure(url: String) {
        val uri = Uri.parse(url)
        if (uri.scheme.equals("http", ignoreCase = true) && !AppConfig.isLocalHost(uri.host)) {
            Console.log("Microphone and camera APIs need HTTPS (or localhost). Loaded URL is $url: navigator.mediaDevices will be unavailable.", LogType.WARNING)
        }
    }

    private fun hasPermission(permission: String): Boolean =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    // MARK: - FreedomBridge.Host

    override fun evaluateJavascript(script: String) {
        if (!destroyed) webView.evaluateJavascript(script, null)
    }

    override fun closeSplashScreen() {
        hideSplash()
        // The web app is in control: no close button, no emergency timer.
        closeVisible = false
        mainHandler.removeCallbacks(emergencyClose)
    }

    override fun backToApp() {
        finish()
    }

    override fun authFailed(message: String) {
        hideSplash()
        showCloseButton()
    }

    override fun searchContacts(text: String, completion: (String) -> Unit) {
        if (hasPermission(Manifest.permission.READ_CONTACTS)) {
            runContactSearch(text, completion)
            return
        }
        // Queue until the user answers; later calls wait behind the same dialog.
        pendingContactSearches.addLast(text to completion)
        if (pendingContactSearches.size == 1) contactsPermission.launch(Manifest.permission.READ_CONTACTS)
    }

    private fun runContactSearch(text: String, completion: (String) -> Unit) {
        lifecycleScope.launch {
            val json = withContext(contactsDispatcher) { ContactsSearch.toJson(contacts.search(text)) }
            completion(json)
        }
    }

    // MARK: - WebViewClient

    private inner class SimulatorWebViewClient : WebViewClient() {
        override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
            // Fallback when the WebView can't run document-start scripts.
            if (!documentStartScriptInstalled) view?.evaluateJavascript(bridgeScript, null)
        }

        override fun onPageFinished(view: WebView?, url: String?) {
            if (view != null && !destroyed) verifyBridge(view)
        }

        override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
            if (request == null || !request.isForMainFrame) return
            Console.log("❌ Navigation failed: ${error?.description} (${request.url})", LogType.ERROR)
            mainHandler.postDelayed({
                hideSplash()
                showCloseButton()
            }, 1_000)
        }

        // Trust self-signed certificates for a local dev server only, so HTTPS is easy.
        @SuppressLint("WebViewClientOnReceivedSslError")
        override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
            if (AppConfig.isLocalHost(error?.url?.let { Uri.parse(it).host })) {
                handler?.proceed()
            } else {
                Console.log("❌ SSL error ${error?.primaryError} for ${error?.url}", LogType.ERROR)
                handler?.cancel()
            }
        }

        // http(s) stays in the WebView (target=_blank too, as on iOS); tel:, mailto:, intent: go to the system.
        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
            val uri = request?.url ?: return false
            return when (uri.scheme?.lowercase()) {
                "http", "https", "about", "data", "blob", "javascript" -> false
                else -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                    } catch (e: ActivityNotFoundException) {
                        Console.log("No app can open $uri", LogType.WARNING)
                    }
                    true
                }
            }
        }
    }

    // MARK: - WebChromeClient

    private inner class SimulatorChromeClient : WebChromeClient() {
        // getUserMedia: grant what the app itself holds a runtime permission for.
        override fun onPermissionRequest(request: PermissionRequest?) {
            request ?: return
            val granted = request.resources.filter { resource ->
                when (resource) {
                    PermissionRequest.RESOURCE_AUDIO_CAPTURE -> hasPermission(Manifest.permission.RECORD_AUDIO)
                    PermissionRequest.RESOURCE_VIDEO_CAPTURE -> hasPermission(Manifest.permission.CAMERA)
                    else -> false
                }
            }
            if (granted.isEmpty()) request.deny() else request.grant(granted.toTypedArray())
            Console.log("🎙️ Media request ${request.resources.joinToString()} → granted ${granted.joinToString().ifEmpty { "nothing" }}")
        }

        override fun onGeolocationPermissionsShowPrompt(origin: String?, callback: GeolocationPermissions.Callback?) {
            val granted = hasPermission(Manifest.permission.ACCESS_FINE_LOCATION) ||
                hasPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            callback?.invoke(origin, granted, false)
        }

        // Page console.* lands in the simulator console too (iOS needs Safari's inspector for this).
        override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean {
            consoleMessage ?: return false
            val type = when (consoleMessage.messageLevel()) {
                ConsoleMessage.MessageLevel.ERROR -> LogType.ERROR
                ConsoleMessage.MessageLevel.WARNING -> LogType.WARNING
                else -> LogType.INFO
            }
            Console.log("[console] ${consoleMessage.message()}", type)
            return true
        }

        override fun onShowFileChooser(
            webView: WebView?,
            filePathCallback: ValueCallback<Array<Uri>>?,
            fileChooserParams: WebChromeClient.FileChooserParams?,
        ): Boolean {
            val intent = fileChooserParams?.createIntent() ?: return false
            fileCallback?.onReceiveValue(null)
            fileCallback = filePathCallback
            return try {
                fileChooser.launch(intent)
                true
            } catch (e: ActivityNotFoundException) {
                fileCallback = null
                false
            }
        }
    }

    /** Fallback channel for WebViews without WebMessageListener; calls arrive on a background thread. */
    private class JsChannel(private val handler: Handler, private val onMessage: (String?) -> Unit) {
        @JavascriptInterface
        fun postMessage(message: String?) {
            handler.post { onMessage(message) }
        }
    }

    companion object {
        private const val EXTRA_URL = "url"
        private const val EXTRA_ENDPOINT = "endpoint"
        private const val EMERGENCY_CLOSE_MS = 10_000L
        private const val BRIDGE_PROBE =
            "typeof window.FreedomApp !== 'undefined' && typeof window.FreedomApp.authorize === 'function'"

        fun intent(context: Context, url: String, endpoint: String): Intent =
            Intent(context, WebViewActivity::class.java)
                .putExtra(EXTRA_URL, url)
                .putExtra(EXTRA_ENDPOINT, endpoint)
    }
}
