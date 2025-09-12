import UIKit
import WebKit
import AVFoundation
import CoreLocation

class IosViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, FreedomBridgeDelegate, CLLocationManagerDelegate {
    // UI
    private let urlTextField = UITextField()
    private let loadButton = UIButton(type: .system)
    private let tokenDelaySlider = UISlider()
    private let tokenDelayLabel = UILabel()
    private let failureRateSlider = UISlider()
    private let failureRateLabel = UILabel()
    private let tokenFormatControl = UISegmentedControl(items: ["JWT", "Simple", "UUID"])
    private let testAuthButton = UIButton(type: .system)
    private let testFailureButton = UIButton(type: .system)
    private let consoleTextView = UITextView()
    private var webView: WKWebView!

    // State
    private var isPageReady = false
    private var pendingLoads = 0
    private let defaults = UserDefaults.standard

    // Bridge
    private var freedomBridge: FreedomBridge!
    private static let sharedProcessPool = WKProcessPool()
    // Permissions
    private let locationManager = CLLocationManager()
    // Effective backend settings for passing into fullscreen controller
    private var effectiveEndpoint: String?
    private var effectiveApiKey: String?
    private var effectiveUseNative: Bool = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Freedom iOS"

        setupPermissions()

        setupUI()
        setupWebView()
        setupFreedomBridge()
        loadSettings()
        updateUIState()

        logToConsole("🚀 Freedom WebView Simulator (iOS) Ready", type: .success)
        logToConsole("Enter a URL and tap Load to test your app", type: .info)
    }

    private func setupUI() {
        // Top controls stack
        let topStack = UIStackView()
        topStack.axis = .horizontal
        topStack.spacing = 8
        topStack.alignment = .fill
        topStack.distribution = .fill
        topStack.translatesAutoresizingMaskIntoConstraints = false

        urlTextField.borderStyle = .roundedRect
        urlTextField.placeholder = "Enter URL (e.g., http://localhost:5173)"
        urlTextField.keyboardType = .URL
        urlTextField.autocapitalizationType = .none
        urlTextField.autocorrectionType = .no
        urlTextField.returnKeyType = .go
        urlTextField.addTarget(self, action: #selector(loadButtonTapped), for: .editingDidEndOnExit)

        loadButton.setTitle("Load", for: .normal)
        loadButton.addTarget(self, action: #selector(loadButtonTapped), for: .touchUpInside)

        topStack.addArrangedSubview(urlTextField)
        topStack.addArrangedSubview(loadButton)
        loadButton.setContentHuggingPriority(.required, for: .horizontal)

        // Sliders and format
        let controlsStack = UIStackView()
        controlsStack.axis = .vertical
        controlsStack.spacing = 8
        controlsStack.alignment = .fill
        controlsStack.distribution = .fill
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        tokenDelayLabel.text = "Token Delay (ms): 1000"
        tokenDelaySlider.minimumValue = 0
        tokenDelaySlider.maximumValue = 5000
        tokenDelaySlider.value = 1000
        tokenDelaySlider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

        failureRateLabel.text = "Failure Rate (%): 0"
        failureRateSlider.minimumValue = 0
        failureRateSlider.maximumValue = 100
        failureRateSlider.value = 0
        failureRateSlider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

        tokenFormatControl.selectedSegmentIndex = 0
        tokenFormatControl.addTarget(self, action: #selector(tokenFormatChanged), for: .valueChanged)

        let buttonsStack = UIStackView()
        buttonsStack.axis = .horizontal
        buttonsStack.spacing = 12
        buttonsStack.alignment = .fill
        buttonsStack.distribution = .fillEqually
        buttonsStack.translatesAutoresizingMaskIntoConstraints = false

        testAuthButton.setTitle("🔐 Test Auth", for: .normal)
        testAuthButton.addTarget(self, action: #selector(testAuthTapped), for: .touchUpInside)
        testFailureButton.setTitle("❌ Test Failure", for: .normal)
        testFailureButton.addTarget(self, action: #selector(testFailureTapped), for: .touchUpInside)

        buttonsStack.addArrangedSubview(testAuthButton)
        buttonsStack.addArrangedSubview(testFailureButton)

        controlsStack.addArrangedSubview(tokenDelayLabel)
        controlsStack.addArrangedSubview(tokenDelaySlider)
        controlsStack.addArrangedSubview(failureRateLabel)
        controlsStack.addArrangedSubview(failureRateSlider)
        controlsStack.addArrangedSubview(tokenFormatControl)
        controlsStack.addArrangedSubview(buttonsStack)

        // Console
        consoleTextView.isEditable = false
        consoleTextView.font = .monospacedSystemFont(ofSize: UIFont.systemFontSize, weight: .regular)
        consoleTextView.backgroundColor = UIColor.secondarySystemBackground
        consoleTextView.translatesAutoresizingMaskIntoConstraints = false
        consoleTextView.heightAnchor.constraint(equalToConstant: 180).isActive = true

        // Container stack
        let container = UIStackView(arrangedSubviews: [topStack, controlsStack, consoleTextView])
        container.axis = .vertical
        container.spacing = 12
        container.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            container.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            container.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        ])
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.processPool = IosViewController.sharedProcessPool
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 280),
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setupFreedomBridge() {
        freedomBridge = FreedomBridge()
        freedomBridge.delegate = self

        // Add message handlers
        webView.configuration.userContentController.add(self, name: "freedomLog")
        webView.configuration.userContentController.add(self, name: "freedomNative")

        // Seed configuration from env or saved defaults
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
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT",
            apiEndpoint: effectiveEndpoint,
            apiKey: effectiveApiKey,
            useNativeFetch: effectiveUseNative
        )
        // Persist for later use when launching fullscreen
        self.effectiveEndpoint = effectiveEndpoint
        self.effectiveApiKey = effectiveApiKey
        self.effectiveUseNative = effectiveUseNative ?? false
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

        // Inject Freedom mock
        let script = WKUserScript(source: freedomBridge.getFreedomMockScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true)
        webView.configuration.userContentController.addUserScript(script)

        logToConsole("✅ Freedom bridge configured", type: .success)
    }

    // MARK: - Permissions
    private func setupPermissions() {
        // Location
        locationManager.delegate = self
        requestLocationIfNeeded()
        // Microphone
        requestMicrophoneIfNeeded()
    }

    private func currentLocationStatus() -> CLAuthorizationStatus {
        if #available(iOS 14.0, *) {
            return locationManager.authorizationStatus
        } else {
            return CLLocationManager.authorizationStatus()
        }
    }

    private func requestLocationIfNeeded() {
        let status = currentLocationStatus()
        switch status {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            logToConsole("Location permission denied. You can enable it in Settings.", type: .warning)
        default:
            break
        }
    }

    private func requestMicrophoneIfNeeded() {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .undetermined:
            session.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    self.logToConsole(granted ? "Microphone permission granted" : "Microphone permission denied", type: granted ? .success : .warning)
                }
            }
        case .denied:
            logToConsole("Microphone permission denied. You can enable it in Settings.", type: .warning)
        case .granted:
            break
        @unknown default:
            break
        }
    }

    // CLLocationManagerDelegate
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = currentLocationStatus()
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            logToConsole("Location permission granted", type: .success)
        case .denied, .restricted:
            logToConsole("Location permission denied", type: .warning)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        // iOS < 14 fallback
        locationManagerDidChangeAuthorization(manager)
    }

    // MARK: - Actions

    @objc private func loadButtonTapped() {
        guard let text = urlTextField.text, !text.isEmpty else {
            logToConsole("❌ Please enter a URL", type: .error)
            return
        }
        var fullURL = text
        if !text.hasPrefix("http://") && !text.hasPrefix("https://") {
            fullURL = "http://" + text
        }
        guard let url = URL(string: fullURL) else {
            logToConsole("❌ Invalid URL: \(text)", type: .error)
            return
        }
        warnIfInsecureContext(url)
        persistSettings()
        // Present fullscreen webview like super apps
        let format = tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT"
        let vc = FullscreenWebViewController(
            initialURL: url,
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: format,
            apiEndpoint: self.effectiveEndpoint,
            apiKey: self.effectiveApiKey,
            useNativeFetch: self.effectiveUseNative
        )
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .coverVertical
        present(vc, animated: true)
        logToConsole("🌐 Presenting fullscreen: \(fullURL)", type: .info)
    }

    @objc private func sliderChanged() {
        tokenDelayLabel.text = "Token Delay (ms): \(Int(tokenDelaySlider.value))"
        failureRateLabel.text = "Failure Rate (%): \(Int(failureRateSlider.value))"
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT"
        )
        freedomBridge.injectConfigUpdate(into: webView) { ok in
            self.logToConsole(ok ? "🔄 Updated page config" : "ℹ️ Page not ready; config will apply on next load", type: ok ? .success : .info)
        }
        persistSettings()
    }

    @objc private func tokenFormatChanged() {
        sliderChanged()
    }

    @objc private func testAuthTapped() {
        logToConsole("🧪 Testing authentication...", type: .info)
        freedomBridge.triggerAuth(in: webView) { token, error in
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

    @objc private func testFailureTapped() {
        logToConsole("🧪 Testing auth failure...", type: .info)
        webView.evaluateJavaScript("window.FreedomWebApp && window.FreedomWebApp.onAuthError && window.FreedomWebApp.onAuthError()") { _, error in
            if let error = error {
                self.logToConsole("❌ Test failed: \(error.localizedDescription)", type: .error)
            } else {
                self.logToConsole("✅ Auth error triggered", type: .warning)
            }
        }
    }

    private func persistSettings() {
        defaults.set(urlTextField.text, forKey: "lastURL")
        defaults.set(Int(tokenDelaySlider.value), forKey: "tokenDelay")
        defaults.set(Int(failureRateSlider.value), forKey: "failureRate")
        defaults.set(tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT", forKey: "tokenFormat")
        let env = ProcessInfo.processInfo.environment
        if let envEndpoint = env["FREEDOM_API_ENDPOINT"], !envEndpoint.isEmpty { defaults.set(envEndpoint, forKey: "apiEndpoint") }
        if let envApiKey = env["FREEDOM_API_KEY"], !envApiKey.isEmpty { defaults.set(envApiKey, forKey: "apiKey") }
        if let envUseNative = env["FREEDOM_USE_NATIVE_FETCH"], !envUseNative.isEmpty {
            let v = envUseNative.lowercased()
            let flag = (v == "1" || v == "true" || v == "yes" || v == "on")
            defaults.set(flag, forKey: "useNativeFetch")
        }
    }

    private func loadSettings() {
        if let savedURL = defaults.string(forKey: "lastURL") { urlTextField.text = savedURL }
        if defaults.object(forKey: "tokenDelay") != nil { tokenDelaySlider.value = Float(defaults.integer(forKey: "tokenDelay")) }
        if defaults.object(forKey: "failureRate") != nil { failureRateSlider.value = Float(defaults.integer(forKey: "failureRate")) }
        if let format = defaults.string(forKey: "tokenFormat") {
            let idx = ["JWT", "Simple", "UUID"].firstIndex(of: format) ?? 0
            tokenFormatControl.selectedSegmentIndex = idx
        }
        tokenDelayLabel.text = "Token Delay (ms): \(Int(tokenDelaySlider.value))"
        failureRateLabel.text = "Failure Rate (%): \(Int(failureRateSlider.value))"
    }

    private func updateUIState() {
        testAuthButton.isEnabled = isPageReady
        testFailureButton.isEnabled = isPageReady
    }

    private func jsString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "'\(escaped)'"
    }

    // MARK: - Logging

    private func colorForType(_ type: FreedomLogType) -> UIColor {
        switch type {
        case .info: return .label
        case .success: return .systemGreen
        case .error: return .systemRed
        case .warning: return .systemOrange
        }
    }

    func logToConsole(_ message: String, type: FreedomLogType = .info) {
        let timestamp: String = {
            let df = DateFormatter()
            df.timeStyle = .medium
            return df.string(from: Date())
        }()
        let prefix: String = {
            switch type {
            case .info: return "ℹ️"
            case .success: return "✅"
            case .error: return "❌"
            case .warning: return "⚠️"
            }
        }()
        let line = "[\(timestamp)] \(prefix) \(message)\n"
        let attrs = [NSAttributedString.Key.foregroundColor: colorForType(type)]
        let attributed = NSAttributedString(string: line, attributes: attrs)
        let text = NSMutableAttributedString(attributedString: consoleTextView.attributedText ?? NSAttributedString())
        text.append(attributed)
        consoleTextView.attributedText = text
        consoleTextView.scrollRangeToVisible(NSRange(location: text.length - 1, length: 1))
        print("Freedom Simulator (iOS): \(message)")
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        logToConsole("✅ Web view loaded", type: .success)
        webView.evaluateJavaScript("typeof window.FreedomApp !== 'undefined'") { result, _ in
            let available = (result as? Bool) ?? false
            self.isPageReady = available
            self.updateUIState()
            if available {
                self.logToConsole("✅ FreedomApp is available in page", type: .success)
                self.freedomBridge.injectConfigUpdate(into: webView) { ok in
                    self.logToConsole(ok ? "🔄 Synchronized config with page" : "ℹ️ Could not sync config (mock not ready)", type: ok ? .success : .info)
                }
            } else {
                self.logToConsole("⚠️ FreedomApp not detected - check injection", type: .warning)
            }
            self.pendingLoads = max(0, self.pendingLoads - 1)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Navigation failed: \(error.localizedDescription)", type: .error)
        isPageReady = false
        updateUIState()
        pendingLoads = max(0, pendingLoads - 1)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Provisional navigation failed: \(error.localizedDescription)", type: .error)
    }

    // Allow target=_blank to open in same webview
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // Trust self-signed certs for localhost during development so HTTPS is easy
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

    // Helpers (secure context warnings)
    private func isLocalhostHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "localhost" || h == "127.0.0.1"
    }

    private func warnIfInsecureContext(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if scheme == "http" && !isLocalhostHost(url.host) {
            logToConsole("Microphone APIs require HTTPS in WKWebView. Loaded URL is \(url.absoluteString). navigator.mediaDevices will be unavailable.", type: .warning)
        }
    }

    // MARK: - WKUIDelegate (Media Capture)
    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        switch type {
        case .microphone:
            decisionHandler(.grant)
        case .camera, .cameraAndMicrophone:
            // Camera not declared; deny to avoid missing usage description crash
            decisionHandler(.deny)
        @unknown default:
            decisionHandler(.deny)
        }
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "freedomLog" {
            if let logData = message.body as? [String: Any], let text = logData["message"] as? String {
                let level = logData["level"] as? String ?? "info"
                let logType: FreedomLogType = {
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
            guard let data = message.body as? [String: Any], let action = data["action"] as? String else {
                logToConsole("❌ freedomNative: invalid message body", type: .error)
                return
            }
            if action == "fetchToken" {
                guard let reqId = data["id"] as? String else {
                    logToConsole("❌ freedomNative.fetchToken missing id", type: .error)
                    return
                }
                let endpoint = data["endpoint"] as? String
                var headers: [String: String] = [:]
                if let hdr = data["headers"] as? [String: Any] {
                    for (k, v) in hdr { if let vs = v as? String { headers[k] = vs } }
                } else if let hdr2 = data["headers"] as? [String: String] {
                    headers = hdr2
                }
                logToConsole("🔎 Native fetch requested (id=\(reqId))", type: .info)
                freedomBridge.nativeFetchToken(overrideEndpoint: endpoint, overrideHeaders: headers) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let token):
                            let script = "(function(){ var nf=window.__FREEDOM_NATIVE_FETCH_INTERNAL__; if(nf){ nf.resolve(\(self.jsString(reqId)), \(self.jsString(token))); } })();"
                            self.webView.evaluateJavaScript(script) { _, err in
                                if let err = err { self.logToConsole("⚠️ Failed to resolve native fetch: \(err.localizedDescription)", type: .warning) }
                                else { self.logToConsole("✅ Native fetch resolved (id=\(reqId))", type: .success) }
                            }
                        case .failure(let error):
                            let script = "(function(){ var nf=window.__FREEDOM_NATIVE_FETCH_INTERNAL__; if(nf){ nf.reject(\(self.jsString(reqId)), \(self.jsString(error.localizedDescription))); } })();"
                            self.webView.evaluateJavaScript(script) { _, err in
                                if let err = err { self.logToConsole("⚠️ Failed to reject native fetch: \(err.localizedDescription)", type: .warning) }
                                else { self.logToConsole("❌ Native fetch rejected (id=\(reqId)): \(error.localizedDescription)", type: .error) }
                            }
                        }
                    }
                }
            } else if action == "dynamicApi" {
                let method = (data["method"] as? String) ?? "GET"
                guard let urlStr = data["url"] as? String, !urlStr.isEmpty else {
                    logToConsole("❌ dynamicApi: missing url", type: .error)
                    return
                }
                var headers: [String: String] = [:]
                if let hdr = data["headers"] as? [String: Any] {
                    for (k, v) in hdr { if let vs = v as? String { headers[k] = vs } }
                } else if let hdr2 = data["headers"] as? [String: String] { headers = hdr2 }
                let postData = data["postData"] as? String
                freedomBridge.nativeDynamicApi(method: method, urlString: urlStr, headers: headers, postData: postData) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let text):
                            let script = "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.dynamicApiResult==='function'){ window.FreedomWebApp.dynamicApiResult(\(self.jsString(text))); } })();"
                            self.webView.evaluateJavaScript(script) { _, err in
                                if let err = err { self.logToConsole("⚠️ dynamicApiResult eval failed: \(err.localizedDescription)", type: .warning) }
                                else { self.logToConsole("✅ dynamicApi success delivered", type: .success) }
                            }
                        case .failure(let error):
                            let errText = "ERROR: \(error.localizedDescription)"
                            let script = "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.dynamicApiResult==='function'){ window.FreedomWebApp.dynamicApiResult(\(self.jsString(errText))); } })();"
                            self.webView.evaluateJavaScript(script) { _, err in
                                if let err = err { self.logToConsole("⚠️ dynamicApi error delivery failed: \(err.localizedDescription)", type: .warning) }
                                else { self.logToConsole("❌ dynamicApi failed: \(error.localizedDescription)", type: .error) }
                            }
                        }
                    }
                }
            } else {
                logToConsole("ℹ️ freedomNative: unsupported action '" + action + "'", type: .warning)
            }
        }
    }
}
