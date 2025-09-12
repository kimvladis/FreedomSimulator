import UIKit
import WebKit
import AVFoundation
import CoreLocation

class FullscreenWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, FreedomBridgeDelegate, CLLocationManagerDelegate {
    private let initialURL: URL
    private let useNativeFetch: Bool
    private let tokenDelay: Int
    private let failureRate: Int
    private let tokenFormat: String
    private let apiEndpoint: String?
    private let apiKey: String?

    private var webView: WKWebView!
    private let freedomBridge = FreedomBridge()
    private let locationManager = CLLocationManager()

    static let sharedProcessPool = WKProcessPool()

    init(initialURL: URL,
         tokenDelay: Int,
         failureRate: Int,
         tokenFormat: String,
         apiEndpoint: String?,
         apiKey: String?,
         useNativeFetch: Bool) {
        self.initialURL = initialURL
        self.tokenDelay = tokenDelay
        self.failureRate = failureRate
        self.tokenFormat = tokenFormat
        self.apiEndpoint = apiEndpoint
        self.apiKey = apiKey
        self.useNativeFetch = useNativeFetch
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .coverVertical
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // Request runtime permissions needed by web content
        setupPermissions()

        // WebView
        let config = WKWebViewConfiguration()
        config.processPool = FullscreenWebViewController.sharedProcessPool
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
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        // Bridge
        freedomBridge.delegate = self
        freedomBridge.updateConfig(
            tokenDelay: tokenDelay,
            failureRate: failureRate,
            tokenFormat: tokenFormat,
            apiEndpoint: apiEndpoint,
            apiKey: apiKey,
            useNativeFetch: useNativeFetch
        )

        // Message handlers
        webView.configuration.userContentController.add(self, name: "freedomLog")
        webView.configuration.userContentController.add(self, name: "freedomNative")

        // Inject script
        let script = WKUserScript(source: freedomBridge.getFreedomMockScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true)
        webView.configuration.userContentController.addUserScript(script)

        // Load
        warnIfInsecureContext(initialURL)
        webView.load(URLRequest(url: initialURL))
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
        // We already requested CLLocation permission at app level; allow JS geolocation for this origin
        decisionHandler(.grant)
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

    // MARK: - Public helpers

    func triggerAuth() {
        freedomBridge.triggerAuth(in: webView) { token, error in
            if let error = error { self.logToConsole("Trigger auth failed: \(error.localizedDescription)", type: .error) }
            else { self.logToConsole("Trigger auth returned: \(token ?? "<none>")", type: .success) }
        }
    }

    func simulateAuthError() {
        webView.evaluateJavaScript("window.FreedomWebApp && window.FreedomWebApp.onAuthError && window.FreedomWebApp.onAuthError()") { _, error in
            if let error = error { self.logToConsole("Simulated error failed: \(error.localizedDescription)", type: .error) }
        }
    }

    // MARK: - FreedomBridgeDelegate

    func logToConsole(_ message: String, type: FreedomLogType) {
        let prefix: String
        switch type {
        case .info: prefix = "ℹ️"
        case .success: prefix = "✅"
        case .error: prefix = "❌"
        case .warning: prefix = "⚠️"
        }
        print("[Fullscreen] \(prefix) \(message)")
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "freedomLog" {
            if let logData = message.body as? [String: Any], let text = logData["message"] as? String {
                let level = logData["level"] as? String ?? "info"
                let logType: FreedomLogType = {
                    switch level { case "success": return .success; case "error": return .error; case "warning": return .warning; default: return .info }
                }()
                logToConsole("[WebView] \(text)", type: logType)
            }
        } else if message.name == "freedomNative" {
            guard let data = message.body as? [String: Any], let action = data["action"] as? String else { return }
            if action == "backToApp" {
                dismiss(animated: true)
            } else if action == "fetchToken" {
                let endpoint = data["endpoint"] as? String
                var headers: [String: String] = [:]
                if let hdr = data["headers"] as? [String: Any] { for (k,v) in hdr { if let vs = v as? String { headers[k] = vs } } }
                else if let hdr2 = data["headers"] as? [String: String] { headers = hdr2 }
                let reqId = (data["id"] as? String) ?? UUID().uuidString
                freedomBridge.nativeFetchToken(overrideEndpoint: endpoint, overrideHeaders: headers) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let token):
                            let script = "(function(){ var nf=window.__FREEDOM_NATIVE_FETCH_INTERNAL__; if(nf){ nf.resolve(\(self.jsString(reqId)), \(self.jsString(token))); } })();"
                            self.webView.evaluateJavaScript(script, completionHandler: nil)
                        case .failure(let error):
                            let script = "(function(){ var nf=window.__FREEDOM_NATIVE_FETCH_INTERNAL__; if(nf){ nf.reject(\(self.jsString(reqId)), \(self.jsString(error.localizedDescription))); } })();"
                            self.webView.evaluateJavaScript(script, completionHandler: nil)
                        }
                    }
                }
            } else if action == "dynamicApi" {
                let method = (data["method"] as? String) ?? "GET"
                guard let urlStr = data["url"] as? String, !urlStr.isEmpty else { return }
                var headers: [String: String] = [:]
                if let hdr = data["headers"] as? [String: Any] { for (k,v) in hdr { if let vs = v as? String { headers[k] = vs } } }
                else if let hdr2 = data["headers"] as? [String: String] { headers = hdr2 }
                let postData = data["postData"] as? String
                freedomBridge.nativeDynamicApi(method: method, urlString: urlStr, headers: headers, postData: postData) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let text):
                            let script = "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.dynamicApiResult==='function'){ window.FreedomWebApp.dynamicApiResult(\(self.jsString(text))); } })();"
                            self.webView.evaluateJavaScript(script, completionHandler: nil)
                        case .failure(let error):
                            let errText = "ERROR: \(error.localizedDescription)"
                            let script = "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.dynamicApiResult==='function'){ window.FreedomWebApp.dynamicApiResult(\(self.jsString(errText))); } })();"
                            self.webView.evaluateJavaScript(script, completionHandler: nil)
                        }
                    }
                }
            }
        }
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

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Verify FreedomApp presence after load and re-sync config
        webView.evaluateJavaScript("typeof window.FreedomApp !== 'undefined' && typeof window.FreedomApp.authorize === 'function'") { result, _ in
            let available = (result as? Bool) ?? false
            if available {
                self.logToConsole("✅ FreedomApp.authorize is available in page", type: .success)
                self.freedomBridge.injectConfigUpdate(into: webView) { ok in
                    self.logToConsole(ok ? "🔄 Synchronized config with page" : "ℹ️ Could not sync config (mock not ready)", type: ok ? .success : .info)
                }
            } else {
                self.logToConsole("⚠️ FreedomApp.authorize not detected - ensuring attachment and reinjecting", type: .warning)
                // Try a quick re-injection of the script for robustness
                let script = WKUserScript(source: self.freedomBridge.getFreedomMockScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true)
                webView.configuration.userContentController.addUserScript(script)
                // Probe again after a short delay
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    webView.evaluateJavaScript("typeof window.FreedomApp !== 'undefined' && typeof window.FreedomApp.authorize === 'function'") { result2, _ in
                        let available2 = (result2 as? Bool) ?? false
                        self.logToConsole(available2 ? "✅ FreedomApp.authorize restored" : "❌ Still not present", type: available2 ? .success : .error)
                    }
                }
            }
        }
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

    // Ensure target=_blank opens in same webview
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Navigation failed: \(error.localizedDescription)", type: .error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Provisional navigation failed: \(error.localizedDescription)", type: .error)
    }
}
