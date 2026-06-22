import UIKit
import WebKit
import AVFoundation
import CoreLocation

class IosViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, FreedomBridgeDelegate, CLLocationManagerDelegate {
    // UI
    private let urlSegmentedControl = UISegmentedControl(items: ["localhost:3000", "chocodev.kz"])
    private let customUrlTextField = UITextField()
    private let themeSegmentedControl = UISegmentedControl(items: ["Light", "Dark"])
    private let languageSegmentedControl = UISegmentedControl(items: ["🇰🇿 KK", "🇷🇺 RU", "🇬🇧 EN"])
    private let loadButton = UIButton(type: .system)
    private let tokenDelaySlider = UISlider()
    private let tokenDelayLabel = UILabel()
    private let failureRateSlider = UISlider()
    private let failureRateLabel = UILabel()
    private let tokenFormatControl = UISegmentedControl(items: ["JWT", "Simple", "UUID"])
    private let testAuthButton = UIButton(type: .system)
    private let testFailureButton = UIButton(type: .system)
    private let phoneTextField = UITextField()
    private let iinTextField = UITextField()
    private let fullNameTextField = UITextField()
    private let consoleTextView = UITextView()
    private var webView: WKWebView!

    // State
    private var isPageReady = false
    private var pendingLoads = 0
    private let defaults = UserDefaults.standard
    
    // Background
    private var gradientLayer: CAGradientLayer?
    private var containerBorderView: UIView?
    private var consoleBorderView: UIView?

    // Bridge
    private var freedomBridge: FreedomBridge!
    // Note: WKProcessPool is deprecated in iOS 15.0+ and no longer has any effect
    // Permissions
    private let locationManager = CLLocationManager()
    // Effective backend settings for passing into fullscreen controller
    private var effectiveEndpoint: String?
    private var effectiveApiKey: String?
    private var effectiveUseNative: Bool = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Freedom iOS"

        setupAnimatedBackground()
        setupPermissions()
        setupHideKeyboardOnTap()

        setupUI()
        setupWebView()
        setupFreedomBridge()
        loadSettings()
        updateUIState()
        
        // Apply initial theme
        let isDark = themeSegmentedControl.selectedSegmentIndex == 1
        updateUITheme(isDark: isDark)

        // Print configuration from .xcconfig
        AppConfig.shared.printConfig()
        
        logToConsole("🚀 Freedom WebView Simulator (iOS) Ready", type: .success)
        logToConsole("Enter a URL and tap Load to test your app", type: .info)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Log when user returns from fullscreen WebView
        if presentedViewController == nil {
            logToConsole("🔄 User returned to main screen", type: .info)
        }
    }
    
    // MARK: - Memory Management
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Cleanup when switching away or app backgrounding
        if isBeingDismissed || isMovingFromParent {
            cleanupWebView()
        }
    }
    
    private func cleanupWebView() {
        guard let webView = webView else { return }
        
        logToConsole("🧹 Cleaning up main WebView instance", type: .info)
        
        // Stop loading
        webView.stopLoading()
        
        // Remove message handlers
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "freedomLog")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "freedomNative")
        
        // Remove user scripts
        webView.configuration.userContentController.removeAllUserScripts()
        
        // Clear delegates
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.scrollView.delegate = nil
        
        // Remove from view hierarchy
        webView.removeFromSuperview()
        
        logToConsole("✅ Main WebView cleaned up", type: .success)
    }
    
    deinit {
        logToConsole("💀 IosViewController deallocating", type: .info)
        cleanupWebView()
    }
    
    private func setupAnimatedBackground() {
        // Create animated gradient background
        let gradient = CAGradientLayer()
        gradient.frame = view.bounds

        view.layer.insertSublayer(gradient, at: 0)
        self.gradientLayer = gradient

        // Load saved theme or default to light
        let savedThemeIndex = defaults.object(forKey: "themeIndex") as? Int ?? 0
        let isDark = savedThemeIndex == 1
        updateGradientColors(isDark: isDark)

        // Skip the infinite gradient animation on the simulator — CAKeyframeAnimation
        // over CGColor arrays plus animated startPoint/endPoint is software-rendered
        // and pegs the CPU, causing visible lag. Keep the animation on real devices.
        #if !targetEnvironment(simulator)
        animateGradient()
        #endif
    }
    
    private func updateGradientColors(isDark: Bool) {
        guard let gradient = gradientLayer else { return }
        
        let colors: [CGColor]
        if isDark {
            // Dark theme colors - neon glow effect
            let color1 = UIColor(hex: "001A1A").cgColor // Very dark teal
            let color2 = UIColor(hex: "003D5C").cgColor // Dark blue
            let color3 = UIColor(hex: "122F1D").cgColor // Neon cyan
            colors = [color1, color2, color3]
        } else {
            // Light theme colors
            let color1 = UIColor(hex: "0DAC30").cgColor // Green
            let color2 = UIColor(hex: "2E8BC1").cgColor // Blue
            let color3 = UIColor(hex: "BBF4E0").cgColor // Light Turquoise
            colors = [color1, color2, color3]
        }
        
        gradient.colors = colors
        gradient.locations = [0.0, 0.5, 1.0]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
    }
    
    private func animateGradient() {
        guard let gradientLayer = gradientLayer else { return }
        
        let isDark = themeSegmentedControl.selectedSegmentIndex == 1
        
        let colors: ([CGColor], [CGColor], [CGColor], [CGColor])
        if isDark {
            // Dark theme animation colors
            let c1 = UIColor(hex: "001A1A").cgColor
            let c2 = UIColor(hex: "003D5C").cgColor
            let c3 = UIColor(hex: "122F1D").cgColor
            let c4 = UIColor(hex: "0066CC").cgColor
            colors = ([c1, c2, c3], [c2, c3, c4], [c3, c4, c1], [c4, c1, c2])
        } else {
            // Light theme animation colors
            let c1 = UIColor(hex: "0DAC30").cgColor
            let c2 = UIColor(hex: "2E8BC1").cgColor
            let c3 = UIColor(hex: "BBF4E0").cgColor
            let c4 = UIColor(hex: "17DBCC").cgColor
            colors = ([c1, c2, c3], [c2, c3, c4], [c3, c4, c1], [c4, c1, c2])
        }
        
        // Keyframe animation for colors
        let animation = CAKeyframeAnimation(keyPath: "colors")
        animation.values = [
            colors.0,
            colors.1,
            colors.2,
            colors.3,
            colors.0
        ]
        animation.keyTimes = [0.0, 0.25, 0.5, 0.75, 1.0]
        animation.duration = 30.0
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        gradientLayer.add(animation, forKey: "gradientAnimation")
        
        // Also animate start and end points for more dynamic effect
        let startPointAnimation = CAKeyframeAnimation(keyPath: "startPoint")
        startPointAnimation.values = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1, y: 0),
            CGPoint(x: 1, y: 1),
            CGPoint(x: 0, y: 1),
            CGPoint(x: 0, y: 0)
        ]
        startPointAnimation.duration = 12.0
        startPointAnimation.repeatCount = .infinity
        startPointAnimation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        let endPointAnimation = CAKeyframeAnimation(keyPath: "endPoint")
        endPointAnimation.values = [
            CGPoint(x: 1, y: 1),
            CGPoint(x: 0, y: 1),
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1, y: 0),
            CGPoint(x: 1, y: 1)
        ]
        endPointAnimation.duration = 12.0
        endPointAnimation.repeatCount = .infinity
        endPointAnimation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        gradientLayer.add(startPointAnimation, forKey: "startPointAnimation")
        gradientLayer.add(endPointAnimation, forKey: "endPointAnimation")
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Update gradient frame on layout changes
        gradientLayer?.frame = view.bounds
    }

    private func setupUI() {
        // Top controls stack
        let topStack = UIStackView()
        topStack.axis = .vertical
        topStack.spacing = 12
        topStack.alignment = .fill
        topStack.distribution = .fill
        topStack.translatesAutoresizingMaskIntoConstraints = false

        urlSegmentedControl.selectedSegmentIndex = 1
        
        // Configure the custom URL text field for localhost option
        customUrlTextField.borderStyle = .roundedRect
        customUrlTextField.placeholder = "Custom Localhost URL"
        customUrlTextField.autocorrectionType = .no
        customUrlTextField.autocapitalizationType = .none
        customUrlTextField.text = defaults.string(forKey: "customLocalhostUrl") ?? "http://localhost:3000"
        customUrlTextField.isHidden = urlSegmentedControl.selectedSegmentIndex != 0
        topStack.addArrangedSubview(customUrlTextField)
        
        urlSegmentedControl.addTarget(self, action: #selector(urlSegmentChanged), for: .valueChanged)
        topStack.addArrangedSubview(urlSegmentedControl)
        
        // Theme selector
        themeSegmentedControl.selectedSegmentIndex = 0
        themeSegmentedControl.addTarget(self, action: #selector(themeChanged), for: .valueChanged)
        topStack.addArrangedSubview(themeSegmentedControl)
        
        // Language selector
        languageSegmentedControl.selectedSegmentIndex = 0
        topStack.addArrangedSubview(languageSegmentedControl)

        // Styled Load Button with Liquid Glass effect (iOS 18+)
        if #available(iOS 26.0, *) {
            logToConsole("Liquid glass", type: .info)
            var config = UIButton.Configuration.glass()
            config.title = "Load"
            config.baseForegroundColor = .black
            config.cornerStyle = .large
            config.buttonSize = .large
            loadButton.configuration = config
        } else {
            // Fallback for older iOS versions - use modern button configuration approach
            var config = UIButton.Configuration.filled()
            config.title = "Load"
            config.baseBackgroundColor = .systemBlue
            config.baseForegroundColor = .white
            config.cornerStyle = .large
            config.buttonSize = .large
            loadButton.configuration = config
        }
        loadButton.addTarget(self, action: #selector(loadButtonTapped), for: .touchUpInside)
        topStack.addArrangedSubview(loadButton)

        // Sliders and format
        let controlsStack = UIStackView()
        controlsStack.axis = .vertical
        controlsStack.spacing = 8
        controlsStack.alignment = .fill
        controlsStack.distribution = .fill
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        // User data fields (first in stack)
        phoneTextField.borderStyle = .roundedRect
        phoneTextField.placeholder = "Phone (e.g., 77777777777)"
        phoneTextField.keyboardType = .phonePad
        phoneTextField.autocorrectionType = .no
        
        iinTextField.borderStyle = .roundedRect
        iinTextField.placeholder = "IIN (e.g., 777777777777)"
        iinTextField.keyboardType = .numberPad
        iinTextField.autocorrectionType = .no
        
        fullNameTextField.borderStyle = .roundedRect
        fullNameTextField.placeholder = "Full Name (e.g., Tester)"
        fullNameTextField.autocapitalizationType = .words
        fullNameTextField.autocorrectionType = .no
        
        controlsStack.addArrangedSubview(phoneTextField)
        controlsStack.addArrangedSubview(iinTextField)
        controlsStack.addArrangedSubview(fullNameTextField)

        // With Telegram auth, the phone is shared via the bot and the iin is collected in-bot,
        // so the manual phone/iin/name fields are unused — hide them and explain why.
        if AppConfig.shared.telegramAuthActive {
            phoneTextField.isHidden = true
            iinTextField.isHidden = true
            fullNameTextField.isHidden = true

            let telegramInfoLabel = UILabel()
            telegramInfoLabel.text = "🔐 Auth via Telegram (@\(AppConfig.shared.telegramBotUsername)) — phone/IIN are collected in the bot"
            telegramInfoLabel.font = .systemFont(ofSize: 13)
            telegramInfoLabel.textColor = .systemGreen
            telegramInfoLabel.numberOfLines = 0
            controlsStack.addArrangedSubview(telegramInfoLabel)
        }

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

        // Container stack (without console) with border only
        let container = UIStackView(arrangedSubviews: [topStack, controlsStack])
        container.axis = .vertical
        container.spacing = 12
        container.translatesAutoresizingMaskIntoConstraints = false
        
        // Add border container (no background)
        let containerBlur = UIView()
        containerBlur.backgroundColor = .clear
        containerBlur.layer.cornerRadius = 16
        containerBlur.layer.borderWidth = 2
        containerBlur.layer.borderColor = UIColor.white.withAlphaComponent(0.3).cgColor
        containerBlur.clipsToBounds = true
        containerBlur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerBlur)
        containerBlur.addSubview(container)
        self.containerBorderView = containerBlur
        
        // Console (separate from stack to enable scrolling) with glass effect
        consoleTextView.isEditable = false
        consoleTextView.isScrollEnabled = true
        consoleTextView.alwaysBounceVertical = true
        consoleTextView.font = .monospacedSystemFont(ofSize: UIFont.systemFontSize, weight: .regular)
        consoleTextView.backgroundColor = .clear
        consoleTextView.translatesAutoresizingMaskIntoConstraints = false
        
        // Add blur background to console
        let consoleBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        consoleBlur.layer.cornerRadius = 16
        consoleBlur.clipsToBounds = true
        consoleBlur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(consoleBlur)
        consoleBlur.contentView.addSubview(consoleTextView)
        self.consoleBorderView = consoleBlur

        NSLayoutConstraint.activate([
            // Container blur constraints
            containerBlur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            containerBlur.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            containerBlur.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            
            // Container constraints
            container.topAnchor.constraint(equalTo: containerBlur.topAnchor, constant: 12),
            container.leadingAnchor.constraint(equalTo: containerBlur.leadingAnchor, constant: 12),
            container.trailingAnchor.constraint(equalTo: containerBlur.trailingAnchor, constant: -12),
            container.bottomAnchor.constraint(equalTo: containerBlur.bottomAnchor, constant: -12),
            
            // Console blur constraints
            consoleBlur.topAnchor.constraint(equalTo: containerBlur.bottomAnchor, constant: 12),
            consoleBlur.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            consoleBlur.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            consoleBlur.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            
            // Console constraints
            consoleTextView.topAnchor.constraint(equalTo: consoleBlur.contentView.topAnchor, constant: 8),
            consoleTextView.leadingAnchor.constraint(equalTo: consoleBlur.contentView.leadingAnchor, constant: 8),
            consoleTextView.trailingAnchor.constraint(equalTo: consoleBlur.contentView.trailingAnchor, constant: -8),
            consoleTextView.bottomAnchor.constraint(equalTo: consoleBlur.contentView.bottomAnchor, constant: -8)
        ])
    }

    @objc private func urlSegmentChanged() {
        let isLocal = urlSegmentedControl.selectedSegmentIndex == 0
        customUrlTextField.isHidden = !isLocal
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        // Note: processPool is deprecated in iOS 15.0+ and no longer has any effect
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // WebView is hidden on main screen - only used for fullscreen mode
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
        let userData: [String: String] = [
            "phone": phoneTextField.text ?? "77777777777",
            "iin": iinTextField.text ?? "777777777777",
            "full_name": fullNameTextField.text ?? "Tester"
        ]
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT",
            apiEndpoint: effectiveEndpoint,
            apiKey: effectiveApiKey,
            useNativeFetch: effectiveUseNative,
            userData: userData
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

    // MARK: - Keyboard Management
    private func setupHideKeyboardOnTap() {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tapGesture.cancelsTouchesInView = false
        view.addGestureRecognizer(tapGesture)
    }
    
    @objc private func dismissKeyboard() {
        view.endEditing(true)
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
        var baseUrlString: String
        if urlSegmentedControl.selectedSegmentIndex == 0 {
            baseUrlString = customUrlTextField.text?.isEmpty == false ? customUrlTextField.text! : "http://localhost:3000"
        } else {
            baseUrlString = "https://ai-chat.chocodev.kz"
        }
        
        // Add theme and language as query parameters
        let theme = themeSegmentedControl.selectedSegmentIndex == 0 ? "light" : "dark"
        let language: String
        switch languageSegmentedControl.selectedSegmentIndex {
        case 1: language = "ru"
        case 2: language = "en"
        default: language = "kk"
        }
        let urlString = "\(baseUrlString)?theme=\(theme)&language=\(language)"
        
        guard let url = URL(string: urlString) else {
            logToConsole("❌ Invalid URL: \(urlString)", type: .error)
            return
        }
        warnIfInsecureContext(url)
        persistSettings()
        // Present fullscreen webview like super apps
        let format = tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT"
        let userData: [String: String] = [
            "phone": phoneTextField.text ?? "77777777777",
            "iin": iinTextField.text ?? "777777777777",
            "full_name": fullNameTextField.text ?? "Tester"
        ]
        let vc = FullscreenWebViewController(
            initialURL: url,
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: format,
            apiEndpoint: self.effectiveEndpoint,
            apiKey: self.effectiveApiKey,
            useNativeFetch: self.effectiveUseNative,
            userData: userData
        )
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .coverVertical
        present(vc, animated: true) {
            // Completion block when presentation is complete
            self.logToConsole("📱 Fullscreen WebView presented", type: .info)
        }
        logToConsole("🌐 Presenting fullscreen: \(urlString)", type: .info)
        logToConsole("🎨 Theme: \(theme)", type: .info)
        logToConsole("🌍 Language: \(language)", type: .info)
        
        // Optional: Track when the fullscreen view is dismissed
        vc.presentingViewController?.view.alpha = 1.0 // Ensure main view is ready when returning
    }

    @objc private func sliderChanged() {
        tokenDelayLabel.text = "Token Delay (ms): \(Int(tokenDelaySlider.value))"
        failureRateLabel.text = "Failure Rate (%): \(Int(failureRateSlider.value))"
        let userData: [String: String] = [
            "phone": phoneTextField.text ?? "77777777777",
            "iin": iinTextField.text ?? "777777777777",
            "full_name": fullNameTextField.text ?? "Tester"
        ]
        freedomBridge.updateConfig(
            tokenDelay: Int(tokenDelaySlider.value),
            failureRate: Int(failureRateSlider.value),
            tokenFormat: tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT",
            userData: userData
        )
        freedomBridge.injectConfigUpdate(into: webView) { ok in
            self.logToConsole(ok ? "🔄 Updated page config" : "ℹ️ Page not ready; config will apply on next load", type: ok ? .success : .info)
        }
        persistSettings()
    }

    @objc private func tokenFormatChanged() {
        sliderChanged()
    }
    
    @objc private func themeChanged() {
        let isDark = themeSegmentedControl.selectedSegmentIndex == 1

        // Update gradient with animation
        UIView.animate(withDuration: 0.5) {
            self.updateGradientColors(isDark: isDark)
            self.updateUITheme(isDark: isDark)
        }

        // Restart animation with new colors (skipped on simulator for perf)
        gradientLayer?.removeAnimation(forKey: "gradientAnimation")
        gradientLayer?.removeAnimation(forKey: "startPointAnimation")
        gradientLayer?.removeAnimation(forKey: "endPointAnimation")
        #if !targetEnvironment(simulator)
        animateGradient()
        #endif

        let themeName = isDark ? "Dark" : "Light"
        logToConsole("🎨 Theme changed to: \(themeName)", type: .info)
        persistSettings()
    }
    
    private func updateUITheme(isDark: Bool) {
        // Text colors
        let textColor: UIColor = isDark ? .white : .black
        let secondaryTextColor: UIColor = isDark ? UIColor(white: 0.8, alpha: 1.0) : UIColor(white: 0.3, alpha: 1.0)
        let textFieldBgColor: UIColor = isDark ? UIColor(white: 0.15, alpha: 0.5) : .white
        
        // Text fields
        phoneTextField.textColor = textColor
        phoneTextField.backgroundColor = textFieldBgColor
        phoneTextField.attributedPlaceholder = NSAttributedString(
            string: "Phone (e.g., 77777777777)",
            attributes: [.foregroundColor: secondaryTextColor]
        )
        
        iinTextField.textColor = textColor
        iinTextField.backgroundColor = textFieldBgColor
        iinTextField.attributedPlaceholder = NSAttributedString(
            string: "IIN (e.g., 777777777777)",
            attributes: [.foregroundColor: secondaryTextColor]
        )
        
        fullNameTextField.textColor = textColor
        fullNameTextField.backgroundColor = textFieldBgColor
        fullNameTextField.attributedPlaceholder = NSAttributedString(
            string: "Full Name (e.g., Tester)",
            attributes: [.foregroundColor: secondaryTextColor]
        )
        
        // Console - Remove any forced textColor setting to let attributed strings control appearance
        // consoleTextView.textColor = .black
        
        // Update border colors with neon glow effect for dark theme
        let borderColor = isDark 
            ? UIColor(hex: "00FFD1").withAlphaComponent(0.6).cgColor 
            : UIColor.white.withAlphaComponent(0.3).cgColor
        
        containerBorderView?.layer.borderColor = borderColor
        
        // Add glow effect to console blur in dark mode
        if isDark {
            consoleBorderView?.layer.shadowColor = UIColor(hex: "00FFD1").cgColor
            consoleBorderView?.layer.shadowOpacity = 0.3
            consoleBorderView?.layer.shadowOffset = CGSize(width: 0, height: 0)
            consoleBorderView?.layer.shadowRadius = 10
            consoleBorderView?.layer.masksToBounds = false
        } else {
            consoleBorderView?.layer.shadowOpacity = 0
            consoleBorderView?.layer.masksToBounds = true
        }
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
    
    // MARK: - WebView Management
    
    /// Manually cleanup and recreate WebView instance
    func recreateWebView() {
        logToConsole("🔄 Recreating WebView instance...", type: .info)
        
        // Cleanup existing WebView
        cleanupWebView()
        
        // Recreate WebView
        setupWebView()
        setupFreedomBridge()
        
        logToConsole("✅ WebView recreated successfully", type: .success)
    }

    private func persistSettings() {
        defaults.set(urlSegmentedControl.selectedSegmentIndex, forKey: "lastURLIndex")
        defaults.set(themeSegmentedControl.selectedSegmentIndex, forKey: "themeIndex")
        defaults.set(languageSegmentedControl.selectedSegmentIndex, forKey: "languageIndex")
        defaults.set(Int(tokenDelaySlider.value), forKey: "tokenDelay")
        defaults.set(Int(failureRateSlider.value), forKey: "failureRate")
        defaults.set(tokenFormatControl.titleForSegment(at: tokenFormatControl.selectedSegmentIndex) ?? "JWT", forKey: "tokenFormat")
        defaults.set(phoneTextField.text, forKey: "userPhone")
        defaults.set(iinTextField.text, forKey: "userIIN")
        defaults.set(fullNameTextField.text, forKey: "userFullName")
        defaults.set(customUrlTextField.text, forKey: "customLocalhostUrl")
        
        // Read from .xcconfig via Info.plist (production-ready)
        let config = AppConfig.shared
        if !config.apiEndpoint.isEmpty {
            defaults.set(config.apiEndpoint, forKey: "apiEndpoint")
        }
        if !config.apiKey.isEmpty {
            defaults.set(config.apiKey, forKey: "apiKey")
        }
        defaults.set(config.useNativeFetch, forKey: "useNativeFetch")
    }

    private func loadSettings() {
        if defaults.object(forKey: "lastURLIndex") != nil {
            urlSegmentedControl.selectedSegmentIndex = defaults.integer(forKey: "lastURLIndex")
        }
        if defaults.object(forKey: "themeIndex") != nil {
            themeSegmentedControl.selectedSegmentIndex = defaults.integer(forKey: "themeIndex")
        }
        if defaults.object(forKey: "languageIndex") != nil {
            languageSegmentedControl.selectedSegmentIndex = defaults.integer(forKey: "languageIndex")
        }
        if defaults.object(forKey: "tokenDelay") != nil { tokenDelaySlider.value = Float(defaults.integer(forKey: "tokenDelay")) }
        if defaults.object(forKey: "failureRate") != nil { failureRateSlider.value = Float(defaults.integer(forKey: "failureRate")) }
        if let format = defaults.string(forKey: "tokenFormat") {
            let idx = ["JWT", "Simple", "UUID"].firstIndex(of: format) ?? 0
            tokenFormatControl.selectedSegmentIndex = idx
        }
        phoneTextField.text = defaults.string(forKey: "userPhone") ?? "77777777777"
        iinTextField.text = defaults.string(forKey: "userIIN") ?? "777777777777"
        fullNameTextField.text = defaults.string(forKey: "userFullName") ?? "Tester"
        customUrlTextField.text = defaults.string(forKey: "customLocalhostUrl") ?? "http://localhost:3000"
        customUrlTextField.isHidden = urlSegmentedControl.selectedSegmentIndex != 0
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
        case .info: return .systemGray
        case .success: return .systemGreen
        case .error: return .systemRed
        case .warning: return .systemOrange
        }
    }

    private static let consoleTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .medium
        return df
    }()

    func logToConsole(_ message: String, type: FreedomLogType = .info) {
        let timestamp = IosViewController.consoleTimestampFormatter.string(from: Date())
        let prefix: String = {
            switch type {
            case .info: return "ℹ️"
            case .success: return "✅"
            case .error: return "❌"
            case .warning: return "⚠️"
            }
        }()
        let line = "[\(timestamp)] \(prefix) \(message)\n"
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: colorForType(type),
            .font: UIFont.monospacedSystemFont(ofSize: UIFont.systemFontSize, weight: .regular)
        ]
        let attributed = NSAttributedString(string: line, attributes: attrs)

        DispatchQueue.main.async {
            // Append directly to textStorage instead of rebuilding the whole
            // attributed string — that was O(n) per log and lagged the UI.
            let storage = self.consoleTextView.textStorage
            storage.append(attributed)

            let length = storage.length
            if length > 0 {
                self.consoleTextView.scrollRangeToVisible(NSRange(location: length - 1, length: 1))
            }
        }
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

// MARK: - UIColor Extension for Hex Colors
extension UIColor {
    convenience init(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")
        
        var rgb: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgb)
        
        let red = CGFloat((rgb & 0xFF0000) >> 16) / 255.0
        let green = CGFloat((rgb & 0x00FF00) >> 8) / 255.0
        let blue = CGFloat(rgb & 0x0000FF) / 255.0
        
        self.init(red: red, green: green, blue: blue, alpha: 1.0)
    }
}

