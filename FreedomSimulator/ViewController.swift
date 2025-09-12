import Cocoa
import WebKit

class ViewController: NSViewController, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate, FreedomBridgeDelegate {

    // UI Outlets
    private var webViewWithFreedom: WKWebView!
    private var webViewPlain: WKWebView!
    private var deviceStack: NSStackView!
    @IBOutlet weak var webViewContainer: NSView!
    @IBOutlet weak var urlTextField: NSTextField!
    @IBOutlet weak var loadButton: NSButton!
    @IBOutlet weak var tokenDelaySlider: NSSlider!
    @IBOutlet weak var tokenDelayLabel: NSTextField!
    @IBOutlet weak var failureRateSlider: NSSlider!
    @IBOutlet weak var failureRateLabel: NSTextField!
    @IBOutlet weak var tokenFormatPopup: NSPopUpButton!
    @IBOutlet weak var consoleTextView: NSTextView!
    @IBOutlet weak var testAuthButton: NSButton!
    @IBOutlet weak var testFailureButton: NSButton!
    @IBOutlet weak var clearConsoleButton: NSButton!

    // UI State
    private var loadingIndicator = NSProgressIndicator()
    private var isPageReady = false
    private let defaults = UserDefaults.standard
    private var pendingLoads = 0

    // Bridge handler
    private var freedomBridge: FreedomBridge!

    // Shared process pool to keep a stable web process and inspector session
    private static let sharedProcessPool = WKProcessPool()

    override func viewDidLoad() {
        super.viewDidLoad()

        setupUI()
        setupWebView()
        setupSpinner()
        setupFreedomBridge(for: webViewWithFreedom)
        loadSettings()
        updateUIState()

        logToConsole("🚀 Freedom WebView Simulator Ready", type: .success)
        logToConsole("Enter a URL and click Load to test your app", type: .info)
    }

    // Provide a realistic iPhone Safari user agent string
    private func iPhoneSafariUserAgent() -> String {
        // iPhone Safari UA (iOS 17 style)
        return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    private func setupWebView() {
        let container = webViewContainer ?? self.view

        // A horizontal stack to hold two iPhone-sized devices
        deviceStack = NSStackView()
        deviceStack.orientation = .horizontal
        deviceStack.alignment = .centerY
        deviceStack.distribution = .equalSpacing
        deviceStack.spacing = 24
        deviceStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(deviceStack)
        NSLayoutConstraint.activate([
            deviceStack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            deviceStack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        // Create two device containers with iPhone size (e.g., iPhone 14: 390x844 pts)
        let iphoneSize = NSSize(width: 390, height: 844)
        let leftDevice = NSView()
        let rightDevice = NSView()
        [leftDevice, rightDevice].forEach { v in
            v.translatesAutoresizingMaskIntoConstraints = false
            v.wantsLayer = true
            v.layer?.cornerRadius = 20
            v.layer?.borderWidth = 1
            v.layer?.borderColor = NSColor.separatorColor.cgColor
            NSLayoutConstraint.activate([
                v.widthAnchor.constraint(equalToConstant: iphoneSize.width),
                v.heightAnchor.constraint(equalToConstant: iphoneSize.height)
            ])
            deviceStack.addArrangedSubview(v)
        }

        // Helper to build a WKWebView with iPhone UA
        func buildWebView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.processPool = ViewController.sharedProcessPool
            configuration.websiteDataStore = .default()
            let wv = WKWebView(frame: .zero, configuration: configuration)
            wv.navigationDelegate = self
            wv.uiDelegate = self
            if #available(macOS 13.3, *) { wv.isInspectable = true }
            // Using default macOS WKWebView UA for maximum compatibility
            wv.translatesAutoresizingMaskIntoConstraints = false
            return wv
        }

        // Left: with FreedomApp injection
        webViewWithFreedom = buildWebView()
        leftDevice.addSubview(webViewWithFreedom)
        NSLayoutConstraint.activate([
            webViewWithFreedom.leadingAnchor.constraint(equalTo: leftDevice.leadingAnchor),
            webViewWithFreedom.trailingAnchor.constraint(equalTo: leftDevice.trailingAnchor),
            webViewWithFreedom.topAnchor.constraint(equalTo: leftDevice.topAnchor),
            webViewWithFreedom.bottomAnchor.constraint(equalTo: leftDevice.bottomAnchor)
        ])

        // Right: plain web view (no FreedomApp injection)
        webViewPlain = buildWebView()
        rightDevice.addSubview(webViewPlain)
        NSLayoutConstraint.activate([
            webViewPlain.leadingAnchor.constraint(equalTo: rightDevice.leadingAnchor),
            webViewPlain.trailingAnchor.constraint(equalTo: rightDevice.trailingAnchor),
            webViewPlain.topAnchor.constraint(equalTo: rightDevice.topAnchor),
            webViewPlain.bottomAnchor.constraint(equalTo: rightDevice.bottomAnchor)
        ])

        logToConsole("✅ Two iPhone-sized WebViews added (left: with Freedom, right: plain)", type: .success)
    }

    private func setupUI() {
        // Set default values for UI elements connected via storyboard
        urlTextField?.stringValue = "http://localhost:5173"
        tokenDelaySlider?.intValue = 1000
        failureRateSlider?.intValue = 0
        tokenFormatPopup?.selectItem(withTitle: "JWT")
        updateSliderLabels()
        // Monospaced console and read-only
        consoleTextView?.isEditable = false
        consoleTextView?.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        // Tooltips
        urlTextField?.toolTip = "Enter URL (e.g., http://localhost:5173)"
        loadButton?.toolTip = "Load the URL into the WebView"
        tokenDelaySlider?.toolTip = "Simulate network latency (ms)"
        failureRateSlider?.toolTip = "Simulate authorization failure rate (%)"
        tokenFormatPopup?.toolTip = "Choose token format"
        testAuthButton?.toolTip = "Trigger FreedomApp.authorize() in the page"
        testFailureButton?.toolTip = "Trigger FreedomWebApp.onAuthError() in the page"
        clearConsoleButton?.toolTip = "Clear console output"
        // SF Symbols on buttons when available
        if #available(macOS 11.0, *) {
            testAuthButton?.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: nil)
            testAuthButton?.imagePosition = .imageLeading
            testFailureButton?.image = NSImage(systemSymbolName: "xmark.octagon.fill", accessibilityDescription: nil)
            testFailureButton?.imagePosition = .imageLeading
            clearConsoleButton?.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            clearConsoleButton?.imagePosition = .imageLeading
        }
        // Disable test buttons until page is ready
        testAuthButton?.isEnabled = false
        testFailureButton?.isEnabled = false
        // Hook token format change if not connected in storyboard
        tokenFormatPopup?.target = self
        tokenFormatPopup?.action = #selector(tokenFormatChanged(_:))
    }

    // MARK: - UI Enhancements

    private func setupSpinner() {
        loadingIndicator.isIndeterminate = true
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .regular
        loadingIndicator.isDisplayedWhenStopped = false
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false

        let container = webViewContainer ?? self.view
        container.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        loadingIndicator.isHidden = true
    }

    private func setLoading(_ loading: Bool) {
        DispatchQueue.main.async {
            self.loadButton?.isEnabled = !loading
            if loading {
                self.loadingIndicator.isHidden = false
                self.loadingIndicator.startAnimation(nil)
            } else {
                self.loadingIndicator.stopAnimation(nil)
                self.loadingIndicator.isHidden = true
            }
        }
    }

    private func decrementPendingLoadsAndMaybeStopSpinner() {
        if pendingLoads > 0 { pendingLoads -= 1 }
        if pendingLoads == 0 { setLoading(false) }
    }

    private func updateUIState() {
        DispatchQueue.main.async {
            self.testAuthButton?.isEnabled = self.isPageReady
            self.testFailureButton?.isEnabled = self.isPageReady
        }
    }

    // MARK: - Persistence

    private func loadSettings() {
        if let savedURL = defaults.string(forKey: "lastURL") {
            urlTextField?.stringValue = savedURL
        }
        if defaults.object(forKey: "tokenDelay") != nil {
            tokenDelaySlider?.integerValue = defaults.integer(forKey: "tokenDelay")
        }
        if defaults.object(forKey: "failureRate") != nil {
            failureRateSlider?.integerValue = defaults.integer(forKey: "failureRate")
        }
        if let format = defaults.string(forKey: "tokenFormat") {
            tokenFormatPopup?.selectItem(withTitle: format)
        }
        // Apply any saved API settings
        let savedEndpoint = defaults.string(forKey: "apiEndpoint")
        let savedApiKey = defaults.string(forKey: "apiKey")
        let savedUseNativeFetch = defaults.object(forKey: "useNativeFetch") as? Bool
        if savedEndpoint != nil || savedApiKey != nil {
            freedomBridge.updateConfig(
                tokenDelay: Int(tokenDelaySlider?.intValue ?? 1000),
                failureRate: Int(failureRateSlider?.intValue ?? 0),
                tokenFormat: tokenFormatPopup?.titleOfSelectedItem ?? "JWT",
                apiEndpoint: savedEndpoint,
                apiKey: savedApiKey,
                useNativeFetch: savedUseNativeFetch
            )
            logToConsole("🔧 Loaded saved API settings", type: .info)
        }
        updateSliderLabels()
    }

    private func persistSettings() {
        defaults.set(urlTextField?.stringValue, forKey: "lastURL")
        defaults.set(tokenDelaySlider?.integerValue ?? 1000, forKey: "tokenDelay")
        defaults.set(failureRateSlider?.integerValue ?? 0, forKey: "failureRate")
        defaults.set(tokenFormatPopup?.titleOfSelectedItem ?? "JWT", forKey: "tokenFormat")
        // Persist API settings if present in environment (or already saved)
        let env = ProcessInfo.processInfo.environment
        if let envEndpoint = env["FREEDOM_API_ENDPOINT"], !envEndpoint.isEmpty {
            defaults.set(envEndpoint, forKey: "apiEndpoint")
        }
        if let envApiKey = env["FREEDOM_API_KEY"], !envApiKey.isEmpty {
            defaults.set(envApiKey, forKey: "apiKey")
        }
        if let envUseNative = env["FREEDOM_USE_NATIVE_FETCH"], !envUseNative.isEmpty {
            let v = envUseNative.lowercased()
            let flag = (v == "1" || v == "true" || v == "yes" || v == "on")
            defaults.set(flag, forKey: "useNativeFetch")
        }
    }

    // MARK: - Actions (extra)

    @IBAction func tokenFormatChanged(_ sender: NSPopUpButton) {
        sliderChanged(sender)
    }

    private func setupFreedomBridge(for targetWebView: WKWebView) {
        freedomBridge = FreedomBridge()
        freedomBridge.delegate = self

        // Add the bridge to the target webview only
        targetWebView.configuration.userContentController.add(self, name: "freedomLog")
        targetWebView.configuration.userContentController.add(self, name: "freedomNative")

        // Seed bridge configuration (prefer env, otherwise saved defaults) before injection
        let env = ProcessInfo.processInfo.environment
        let envEndpoint = env["FREEDOM_API_ENDPOINT"]
        let envApiKey = env["FREEDOM_API_KEY"]
        let envUseNative = env["FREEDOM_USE_NATIVE_FETCH"]
        let savedEndpoint = defaults.string(forKey: "apiEndpoint")
        let savedApiKey = defaults.string(forKey: "apiKey")
        let savedUseNative = defaults.object(forKey: "useNativeFetch") as? Bool
        let effectiveEndpoint = (envEndpoint?.isEmpty == false) ? envEndpoint : savedEndpoint
        let effectiveApiKey = (envApiKey?.isEmpty == false) ? envApiKey : savedApiKey
        let effectiveUseNative: Bool? = {
            if let val = envUseNative, !val.isEmpty {
                let v = val.lowercased()
                return (v == "1" || v == "true" || v == "yes" || v == "on")
            }
            return savedUseNative
        }()
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider?.intValue ?? 1000),
            failureRate: Int(failureRateSlider?.intValue ?? 0),
            tokenFormat: tokenFormatPopup?.titleOfSelectedItem ?? "JWT",
            apiEndpoint: effectiveEndpoint,
            apiKey: effectiveApiKey,
            useNativeFetch: effectiveUseNative
        )
        // Save env-provided settings for next launches (Finder/`open` won't pass env)
        if let envEndpoint, !envEndpoint.isEmpty { defaults.set(envEndpoint, forKey: "apiEndpoint") }
        if let envApiKey, !envApiKey.isEmpty { defaults.set(envApiKey, forKey: "apiKey") }
        if let envUseNative, !envUseNative.isEmpty {
            let v = envUseNative.lowercased()
            let flag = (v == "1" || v == "true" || v == "yes" || v == "on")
            defaults.set(flag, forKey: "useNativeFetch")
        }
        if (effectiveApiKey ?? "").isEmpty {
            logToConsole("ℹ️ No API key configured. Set FREEDOM_API_KEY in the Xcode scheme or via UserDefaults (apiKey)", type: .warning)
        }
        if effectiveUseNative == true {
            logToConsole("🔁 Using native-side token fetch via message handler", type: .info)
        }

        // Inject Freedom mock script
        let script = WKUserScript(
            source: freedomBridge.getFreedomMockScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        targetWebView.configuration.userContentController.addUserScript(script)

        logToConsole("✅ Freedom bridge configured for left WebView", type: .success)
    }

    // MARK: - Actions

    @IBAction func loadButtonClicked(_ sender: Any) {
        guard let urlString = urlTextField?.stringValue,
              !urlString.isEmpty else {
            logToConsole("❌ Please enter a URL", type: .error)
            return
        }

        // Add http:// if no scheme
        var fullURL = urlString
        if !urlString.hasPrefix("http://") && !urlString.hasPrefix("https://") {
            fullURL = "http://" + urlString
        }

        guard let url = URL(string: fullURL) else {
            logToConsole("❌ Invalid URL: \(urlString)", type: .error)
            return
        }

        logToConsole("🌐 Loading: \(fullURL)", type: .info)

        // Update bridge configuration before loading (applies to left view)
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider?.intValue ?? 1000),
            failureRate: Int(failureRateSlider?.intValue ?? 0),
            tokenFormat: tokenFormatPopup?.titleOfSelectedItem ?? "JWT"
        )

        persistSettings()
        pendingLoads = 2
        setLoading(true)
        isPageReady = false
        updateUIState()
        let request = URLRequest(url: url)
        webViewWithFreedom.load(request)
        webViewPlain.load(request)
    }

    @IBAction func sliderChanged(_ sender: Any) {
        updateSliderLabels()

        // Update bridge config
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider?.intValue ?? 1000),
            failureRate: Int(failureRateSlider?.intValue ?? 0),
            tokenFormat: tokenFormatPopup?.titleOfSelectedItem ?? "JWT"
        )

        freedomBridge.injectConfigUpdate(into: webViewWithFreedom) { success in
            self.logToConsole(success ? "🔄 Updated page config" : "ℹ️ Page not ready; config will apply on next load", type: success ? .success : .info)
        }
        persistSettings()
    }

    @IBAction func testAuthClicked(_ sender: Any) {
        logToConsole("🧪 Testing authentication...", type: .info)

        guard webViewWithFreedom != nil else {
            logToConsole("❌ WebView not available for testing", type: .error)
            return
        }

        freedomBridge.triggerAuth(in: webViewWithFreedom) { token, error in
            DispatchQueue.main.async {
                if let error = error {
                    self.logToConsole("❌ Test failed: \(error.localizedDescription)", type: .error)
                } else if let token = token {
                    self.logToConsole("✅ Test successful: \(String(token.prefix(50)))...", type: .success)
                } else {
                    self.logToConsole("⚠️ No token returned", type: .warning)
                }
            }
        }
    }

    @IBAction func testFailureClicked(_ sender: Any) {
        logToConsole("🧪 Testing auth failure...", type: .info)

        guard webViewWithFreedom != nil else {
            logToConsole("❌ WebView not available for testing", type: .error)
            return
        }

        webViewWithFreedom.evaluateJavaScript("window.FreedomWebApp && window.FreedomWebApp.onAuthError && window.FreedomWebApp.onAuthError()") { result, error in
            if let error = error {
                self.logToConsole("❌ Test failed: \(error.localizedDescription)", type: .error)
            } else {
                self.logToConsole("✅ Auth error triggered", type: .warning)
            }
        }
    }

    @IBAction func clearConsoleClicked(_ sender: Any) {
        consoleTextView?.string = ""
    }

    private func updateSliderLabels() {
        tokenDelayLabel?.stringValue = "\(tokenDelaySlider?.intValue ?? 0)"
        failureRateLabel?.stringValue = "\(failureRateSlider?.intValue ?? 0)"
    }

    // Safely embed Swift strings in JavaScript code
    private func jsString(_ value: String) -> String {
        // Avoid JSONSerialization here because it throws for non-array/dictionary top-level values
        // on some platforms unless .fragmentsAllowed is used, which may not be available.
        // Manually escape characters for a single-quoted JS string literal.
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "'\(escaped)'"
    }

    // MARK: - Console Logging
    enum LogType {
        case info, success, error, warning

        var color: NSColor {
            switch self {
            case .info: return .labelColor
            case .success: return .systemGreen
            case .error: return .systemRed
            case .warning: return .systemOrange
            }
        }

        var prefix: String {
            switch self {
            case .info: return "ℹ️"
            case .success: return "✅"
            case .error: return "❌"
            case .warning: return "⚠️"
            }
        }
    }

    func logToConsole(_ message: String, type: LogType) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let logMessage = "[\(timestamp)] \(type.prefix) \(message)\n"

        let attributedString = NSMutableAttributedString(string: logMessage)
        attributedString.addAttribute(.foregroundColor, value: type.color, range: NSRange(location: 0, length: attributedString.length))

        DispatchQueue.main.async {
            self.consoleTextView.textStorage?.append(attributedString)
            self.consoleTextView.scrollToEndOfDocument(nil)
        }

        // Also print to Xcode console
        print("Freedom Simulator: \(message)")
    }

    // MARK: - FreedomBridgeDelegate (bridge iOS/mac log types)
    func logToConsole(_ message: String, type: FreedomLogType) {
        let mapped: LogType
        switch type {
        case .info: mapped = .info
        case .success: mapped = .success
        case .error: mapped = .error
        case .warning: mapped = .warning
        }
        self.logToConsole(message, type: mapped)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === webViewWithFreedom {
            logToConsole("✅ With-Freedom web view loaded", type: .success)
            webView.evaluateJavaScript("typeof window.FreedomApp !== 'undefined'") { result, _ in
                let available = (result as? Bool) ?? false
                self.isPageReady = available
                self.updateUIState()
                if available {
                    self.logToConsole("✅ FreedomApp is available in page", type: .success)
                    // Ensure the in-page config is updated to the latest values after each load
                    self.freedomBridge.injectConfigUpdate(into: self.webViewWithFreedom) { success in
                        self.logToConsole(success ? "🔄 Synchronized config with page" : "ℹ️ Could not sync config (mock not ready)", type: success ? .success : .info)
                    }
                } else {
                    self.logToConsole("⚠️ FreedomApp not detected - check injection", type: .warning)
                }
                self.decrementPendingLoadsAndMaybeStopSpinner()
            }
        } else if webView === webViewPlain {
            logToConsole("✅ Plain web view loaded", type: .success)
            decrementPendingLoadsAndMaybeStopSpinner()
        } else {
            decrementPendingLoadsAndMaybeStopSpinner()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Navigation failed: \(error.localizedDescription)", type: .error)
        if webView === webViewWithFreedom {
            isPageReady = false
            updateUIState()
        }
        decrementPendingLoadsAndMaybeStopSpinner()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        logToConsole("🌐 Starting navigation...", type: .info)
    }

    // Handle self-signed localhost certificates during development
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let host = challenge.protectionSpace.host
        if host == "localhost" || host == "127.0.0.1" {
            if let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
        }
        completionHandler(.performDefaultHandling, nil)
    }

    // Better error visibility and fallback from https->http for localhost
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        logToConsole("❌ Provisional navigation failed: \(nsErr.code) - \(nsErr.localizedDescription)", type: .error)

        // Attempt fallback to http for localhost if cert issues occur
        if let failingURL = nsErr.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           (failingURL.host == "localhost" || failingURL.host == "127.0.0.1"),
           failingURL.scheme == "https" {
            var comps = URLComponents(url: failingURL, resolvingAgainstBaseURL: false)
            comps?.scheme = "http"
            if let httpURL = comps?.url {
                logToConsole("↪️ Retrying over HTTP: \(httpURL.absoluteString)", type: .info)
                webView.load(URLRequest(url: httpURL))
            }
        }

        if webView === webViewWithFreedom {
            isPageReady = false
            updateUIState()
        }
        decrementPendingLoadsAndMaybeStopSpinner()
    }

    // Ensure target=_blank opens in the same webview instead of doing nothing
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "freedomLog" {
            if let logData = message.body as? [String: Any],
               let text = logData["message"] as? String {
                let level = logData["level"] as? String ?? "info"
                let logType: LogType = {
                    switch level {
                    case "success": return .success
                    case "error": return .error
                    case "warning": return .warning
                    default: return .info
                    }
                }()
                logToConsole("[WebView] \(text)", type: logType)
            }
        } else if message.name == "freedomNative" {
            // For macOS build, keep the message handler minimal to avoid Swift compiler instability.
            // iOS target implements full behavior.
            logToConsole("ℹ️ freedomNative messages are not handled on macOS in this build", type: .info)
        }
    }
}
