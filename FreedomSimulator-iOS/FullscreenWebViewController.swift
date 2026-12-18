import UIKit
import WebKit
import AVFoundation
import CoreLocation
import SafariServices

extension UIViewController {
    /// FreedomApp.navigate / openInBrowser: the superapp opens a partner page (a payment page) in
    /// its in-app browser over the mini-app; here that is SFSafariViewController. Only http(s):
    /// anything else is logged and dropped, as the web app's own URL filter does.
    func openInAppBrowser(_ raw: String?, log: (String, FreedomLogType) -> Void) {
        guard let raw, let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else {
            log("❌ openUrl: not an http(s) link", .error)
            return
        }
        log("🌐 openUrl: \(scheme)://\(url.host ?? "") in the in-app browser", .info)
        let top = presentedViewController ?? self
        top.present(SFSafariViewController(url: url), animated: true)
    }
}

class FullscreenWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, FreedomBridgeDelegate, CLLocationManagerDelegate {
    private let initialURL: URL
    private let apiEndpoint: String?
    private let credentials: LoginCredentials

    private var webView: WKWebView!
    private let freedomBridge = FreedomBridge()
    private let locationManager = CLLocationManager()
    private var splashScreen: SplashScreenView?
    private var splashScreenHidden = false
    private var webAppControlledSplash = false // Track if web app controls splash
    private var closeButton: UIButton?
    private var emergencyCloseTimer: Timer?

    /// Receives every native, bridge and web log line so the main screen's console shows the
    /// mini app's session. May be called off the main thread. Unset, lines go to stdout only.
    var onLog: ((String, FreedomLogType) -> Void)?

    static let sharedProcessPool = WKProcessPool()

    init(initialURL: URL,
         apiEndpoint: String?,
         credentials: LoginCredentials) {
        self.initialURL = initialURL
        self.apiEndpoint = apiEndpoint
        self.credentials = credentials
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .coverVertical
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - Memory Management
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Cleanup when the view controller is being dismissed
        if isBeingDismissed || isMovingFromParent {
            logToConsole("🧹 Starting WebView cleanup on dismiss", type: .info)
            cleanupWebView()
        }
    }
    
    private func cleanupWebView() {
        guard let webView = webView else { return }
        
        logToConsole("🔄 Cleaning up WebView instance...", type: .info)
        
        // Stop all loading
        webView.stopLoading()
        
        // Remove message handlers to prevent retain cycles
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "freedomLog")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "freedomNative")
        
        // Remove all user scripts
        webView.configuration.userContentController.removeAllUserScripts()
        
        // Clear delegates to prevent retain cycles
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.scrollView.delegate = nil
        
        // Remove from superview
        webView.removeFromSuperview()
        
        // Clean up close button
        closeButton?.layer.removeAllAnimations()
        closeButton?.removeFromSuperview()
        closeButton = nil
        
        // Clean up splash screen
        splashScreen?.removeFromSuperview()
        splashScreen = nil
        
        // Cancel emergency timer
        cancelEmergencyCloseTimer()
        
        // Clear reference
        self.webView = nil
        
        logToConsole("✅ WebView cleanup completed", type: .success)
    }
    
    deinit {
        logToConsole("💀 FullscreenWebViewController deallocating", type: .info)
        cleanupWebView()
    }
    
    // MARK: - UI Setup
    
    private func setupCloseButton() {
        // Use custom type to avoid system tinting conflicts
        let closeBtn = UIButton(type: .custom)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        
        // Initially hidden - will be shown if web app doesn't control splash
        closeBtn.alpha = 0
        closeBtn.isHidden = true
        
        // Create Liquid Glass effect (Real iOS 26+ implementation)
        if #available(iOS 26.0, *) {
            // Use real Liquid Glass API - UIGlassEffect (iOS 26+)
            let glassEffect = UIGlassEffect()
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.15)
            glassEffect.isInteractive = true
            
            let glassView = UIVisualEffectView(effect: glassEffect)
            glassView.layer.cornerRadius = 20
            glassView.clipsToBounds = true
            glassView.translatesAutoresizingMaskIntoConstraints = false
            glassView.isUserInteractionEnabled = false
            
            // Create content view for the button text inside glass effect
            let contentView = UIView()
            contentView.translatesAutoresizingMaskIntoConstraints = false
            contentView.backgroundColor = .clear
            contentView.isUserInteractionEnabled = false
            
            let buttonLabel = UILabel()
            buttonLabel.text = "✕"
            buttonLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
            buttonLabel.textColor = .white
            buttonLabel.textAlignment = .center
            buttonLabel.translatesAutoresizingMaskIntoConstraints = false
            
            // Add shadow for better visibility on glass
            buttonLabel.layer.shadowColor = UIColor.black.cgColor
            buttonLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
            buttonLabel.layer.shadowRadius = 2
            buttonLabel.layer.shadowOpacity = 0.3
            
            glassView.contentView.addSubview(contentView)
            contentView.addSubview(buttonLabel)
            
            closeBtn.insertSubview(glassView, at: 0)
            
            NSLayoutConstraint.activate([
                // Glass view constraints
                glassView.topAnchor.constraint(equalTo: closeBtn.topAnchor),
                glassView.leadingAnchor.constraint(equalTo: closeBtn.leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: closeBtn.trailingAnchor),
                glassView.bottomAnchor.constraint(equalTo: closeBtn.bottomAnchor),
                
                // Content view constraints
                contentView.topAnchor.constraint(equalTo: glassView.contentView.topAnchor),
                contentView.leadingAnchor.constraint(equalTo: glassView.contentView.leadingAnchor),
                contentView.trailingAnchor.constraint(equalTo: glassView.contentView.trailingAnchor),
                contentView.bottomAnchor.constraint(equalTo: glassView.contentView.bottomAnchor),
                
                // Label constraints
                buttonLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                buttonLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
            ])
            
        } else {
            // Lightweight glass fallback: a single blur + thin border + label.
            // The previous version stacked two UIVisualEffectViews, a reflection
            // CAGradientLayer, a tint, and two border views which tanked FPS
            // (especially in the simulator).
            let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            blurView.layer.cornerRadius = 20
            blurView.clipsToBounds = true
            blurView.translatesAutoresizingMaskIntoConstraints = false
            blurView.isUserInteractionEnabled = false
            blurView.layer.borderWidth = 0.5
            blurView.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor

            let buttonLabel = UILabel()
            buttonLabel.text = "✕"
            buttonLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
            buttonLabel.textColor = .white
            buttonLabel.textAlignment = .center
            buttonLabel.translatesAutoresizingMaskIntoConstraints = false
            buttonLabel.isUserInteractionEnabled = false

            closeBtn.insertSubview(blurView, at: 0)
            blurView.contentView.addSubview(buttonLabel)

            NSLayoutConstraint.activate([
                blurView.topAnchor.constraint(equalTo: closeBtn.topAnchor),
                blurView.leadingAnchor.constraint(equalTo: closeBtn.leadingAnchor),
                blurView.trailingAnchor.constraint(equalTo: closeBtn.trailingAnchor),
                blurView.bottomAnchor.constraint(equalTo: closeBtn.bottomAnchor),

                buttonLabel.centerXAnchor.constraint(equalTo: blurView.contentView.centerXAnchor),
                buttonLabel.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor)
            ])
        }
        
        // Touch events handling: Use standard UIButton highlights instead of manual transform 
        // to prevent hit-testing bugs when scaled out of bounds.
        closeBtn.showsTouchWhenHighlighted = true
        
        view.addSubview(closeBtn)
        self.closeButton = closeBtn
        
        let safeArea: UILayoutGuide
        if #available(iOS 26.0, *) {
            safeArea = view.layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
        } else {
            safeArea = view.safeAreaLayoutGuide
        }
        NSLayoutConstraint.activate([
            closeBtn.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 10),
            closeBtn.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 10),
            closeBtn.widthAnchor.constraint(equalToConstant: 44),
            closeBtn.heightAnchor.constraint(equalToConstant: 44)
        ])
    }
    
    @objc private func closeButtonTapped() {
        logToConsole("🔙 User tapped close button", type: .info)
        
        dismiss(animated: true) {
            self.logToConsole("✅ WebView dismissed successfully", type: .success)
        }
    }
    
    private func showCloseButton() {
        guard let button = closeButton else { return }
        
        logToConsole("👆 Showing close button (web app didn't control splash)", type: .info)
        
        // Always make sure it's on top of WKWebView and other elements
        view.bringSubviewToFront(button)
        button.isHidden = false
        
        // Liquid Glass-style appearance animation
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.3, options: [.allowUserInteraction], animations: {
            button.alpha = 1.0
            button.transform = CGAffineTransform(scaleX: 1.0, y: 1.0)
        }, completion: nil)
        
        // Add subtle glow effect for glass appearance
        if #available(iOS 26.0, *) {
            // Real Liquid Glass already has interactive properties
            button.layer.shadowColor = UIColor.white.cgColor
            button.layer.shadowOffset = CGSize(width: 0, height: 0)
            button.layer.shadowRadius = 12
            button.layer.shadowOpacity = 0.4
        } else {
            // Enhanced glow for fallback implementation
            button.layer.shadowColor = UIColor.white.cgColor
            button.layer.shadowOffset = CGSize(width: 0, height: 0)
            button.layer.shadowRadius = 8
            button.layer.shadowOpacity = 0.3
        }
    }
    

    
    private func hideCloseButton() {
        guard let button = closeButton else { return }
        
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [], animations: {
            button.alpha = 0.0
            button.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        }, completion: { _ in
            button.isHidden = true
            button.transform = .identity
            
            // Remove glow effect
            button.layer.shadowOpacity = 0
        })
    }
    
    // MARK: - Public Methods
    
    /// Force show close button (for emergency cases)
    func forceShowCloseButton() {
        logToConsole("🚨 Force showing close button", type: .warning)
        showCloseButton()
    }
    
    private func startEmergencyCloseTimer() {
        // Show close button after 10 seconds as emergency fallback so the user is
        // never stuck behind the splash if the web app never signals readiness.
        emergencyCloseTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }

            if self.closeButton?.isHidden == true {
                self.logToConsole("🚨 Emergency close button activation after 10 seconds", type: .warning)
                self.showCloseButton()
            }
        }
    }
    
    private func cancelEmergencyCloseTimer() {
        emergencyCloseTimer?.invalidate()
        emergencyCloseTimer = nil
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
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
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
        
        // Add close button for easy exit
        setupCloseButton()

        // Show splash screen AFTER webView is added so it appears on top
        showSplashScreen()

        // Bridge
        freedomBridge.delegate = self
        freedomBridge.updateConfig(
            apiEndpoint: apiEndpoint,
            credentials: credentials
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
        
        // Start emergency timer - show close button after 30 seconds regardless
        startEmergencyCloseTimer()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Ensure splash screen is visible and on top
        if let splash = splashScreen, !splashScreenHidden {
            view.bringSubviewToFront(splash)
            logToConsole("📱 View appeared - splash screen brought to front", type: .info)
        }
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
    
    // MARK: - Splash Screen
    private func showSplashScreen() {
        // Reset state
        splashScreenHidden = false
        
        let splash = SplashScreenView(frame: view.bounds)
        splash.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        splash.startAnimating()
        view.addSubview(splash)
        splashScreen = splash
        
        logToConsole("🚀 Splash screen displayed", type: .info)
    }
    
    private func hideSplashScreen() {
        guard !splashScreenHidden, let splash = splashScreen else { return }
        splashScreenHidden = true
        
        logToConsole("🎯 Hiding splash screen", type: .info)
        splash.hide(animated: true) { [weak self] in
            self?.splashScreen = nil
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

    // MARK: - WKUIDelegate (window.open)

    /// window.open(url, "_blank"): the A2UI Button with href (a payment link) opens this way,
    /// not through FreedomApp.navigate. Without this delegate method WKWebView drops the call.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        openInAppBrowser(navigationAction.request.url?.absoluteString) { self.logToConsole($0, type: $1) }
        return nil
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

    // MARK: - FreedomBridgeDelegate

    func logToConsole(_ message: String, type: FreedomLogType) {
        if let onLog {
            onLog(message, type)
            return
        }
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
            } else if action == "closeSplashScreen" {
                logToConsole("Web app requested splash screen close", type: .info)
                webAppControlledSplash = true
                hideSplashScreen()
                // Don't show close button since web app is in control
                hideCloseButton()
                // Cancel emergency timer since web app is working properly
                cancelEmergencyCloseTimer()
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
                            // Auth failed or timed out — don't leave the user stuck behind the splash.
                            self.logToConsole("❌ Auth failed: \(error.localizedDescription) — hiding splash", type: .error)
                            self.hideSplashScreen()
                            self.showCloseButton()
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
            } else if action == "searchContacts" {
                let text = (data["text"] as? String) ?? ""
                // Completes on main with a JSON array literal, passed to JS as-is (not as a string).
                freedomBridge.nativeSearchContacts(text: text) { json in
                    let script = "(function(){ if(window.FreedomWebApp && typeof window.FreedomWebApp.onContactsResult==='function'){ window.FreedomWebApp.onContactsResult(\(json)); } })();"
                    self.webView.evaluateJavaScript(script, completionHandler: nil)
                }
            } else if action == "openUrl" {
                openInAppBrowser(data["url"] as? String) { self.logToConsole($0, type: $1) }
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
                // No fixed auto-hide: the splash stays up until the web app calls
                // closeSplashScreen (success) or the native auth flow fails/times out
                // (handled in the fetchToken message handler below). This prevents the
                // splash from disappearing while authorization is still in progress.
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
                        
                        // If still not available, hide splash screen after reasonable delay
                        if !available2 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                self.logToConsole("Auto-hiding splash screen due to setup issues", type: .info)
                                self.hideSplashScreen()
                                
                                // Show close button since web app is not functioning properly
                                self.showCloseButton()
                            }
                        }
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
        // Hide splash screen on navigation failure and show close button
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.hideSplashScreen()
            self.showCloseButton()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logToConsole("❌ Provisional navigation failed: \(error.localizedDescription)", type: .error)
        // Hide splash screen on navigation failure and show close button
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.hideSplashScreen()
            self.showCloseButton()
        }
    }
}
