import SwiftUI
import UIKit
import WebKit
import AVFoundation
import CoreLocation

// MARK: - Console model

/// One line in the simulator's debug console.
struct ConsoleEntry: Identifiable {
    let id = UUID()
    let date: Date
    let type: FreedomLogType
    let message: String
}

/// Holds the running log shown on the main screen. Plain `ObservableObject`
/// (not `@MainActor`) so callbacks from CoreLocation / AVAudioSession can append
/// via `DispatchQueue.main.async` without actor-isolation friction.
final class ConsoleStore: ObservableObject {
    @Published private(set) var entries: [ConsoleEntry] = []
    private let maxEntries = 500

    static let timestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .medium
        return df
    }()

    func log(_ message: String, type: FreedomLogType = .info) {
        entries.append(ConsoleEntry(date: Date(), type: type, message: message))
        // Keep memory bounded — the console is long-lived during a QA session.
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        print("Freedom Simulator (iOS): \(message)")
    }

    func clear() { entries.removeAll() }

    func plainText(filter: ConsoleFilter) -> String {
        entries
            .filter { filter.includes($0.type) }
            .map { "[\(Self.timestampFormatter.string(from: $0.date))] \($0.type.prefix) \($0.message)" }
            .joined(separator: "\n")
    }
}

/// Console level filter so errors don't drown in info lines.
enum ConsoleFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case warnings = "Warnings+"
    case errors = "Errors"

    var id: String { rawValue }

    func includes(_ type: FreedomLogType) -> Bool {
        switch self {
        case .all: return true
        case .warnings: return type == .warning || type == .error
        case .errors: return type == .error
        }
    }
}

extension FreedomLogType {
    var prefix: String {
        switch self {
        case .info: return "ℹ️"
        case .success: return "✅"
        case .error: return "❌"
        case .warning: return "⚠️"
        }
    }

    var color: Color {
        switch self {
        case .info: return .secondary
        case .success: return .green
        case .error: return .red
        case .warning: return .orange
        }
    }
}

// MARK: - Launch config

/// Everything the fullscreen WebView needs to start.
struct LaunchConfig {
    let url: URL
    let endpoint: String?
    let credentials: LoginCredentials
}

// MARK: - Permissions

/// Primes Location + Microphone permission early (mirrors the old ViewController
/// behaviour) and routes status changes into the console.
final class PermissionsPrimer: NSObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    private weak var console: ConsoleStore?
    private var didPrime = false

    func prime(console: ConsoleStore) {
        self.console = console
        guard !didPrime else { return }
        didPrime = true
        locationManager.delegate = self
        requestLocationIfNeeded()
        requestMicrophoneIfNeeded()
        requestCameraIfNeeded()
    }

    private func log(_ message: String, _ type: FreedomLogType) {
        DispatchQueue.main.async { [weak console] in console?.log(message, type: type) }
    }

    private func currentStatus() -> CLAuthorizationStatus {
        if #available(iOS 14.0, *) {
            return locationManager.authorizationStatus
        } else {
            return CLLocationManager.authorizationStatus()
        }
    }

    private func requestLocationIfNeeded() {
        switch currentStatus() {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            log("Location permission denied. You can enable it in Settings.", .warning)
        default:
            break
        }
    }

    private func requestMicrophoneIfNeeded() {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .undetermined:
            session.requestRecordPermission { granted in
                self.log(granted ? "Microphone permission granted" : "Microphone permission denied",
                         granted ? .success : .warning)
            }
        case .denied:
            log("Microphone permission denied. You can enable it in Settings.", .warning)
        case .granted:
            break
        @unknown default:
            break
        }
    }

    private func requestCameraIfNeeded() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                self.log(granted ? "Camera permission granted" : "Camera permission denied",
                         granted ? .success : .warning)
            }
        case .denied, .restricted:
            log("Camera permission denied. You can enable it in Settings.", .warning)
        case .authorized:
            break
        @unknown default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch currentStatus() {
        case .authorizedAlways, .authorizedWhenInUse:
            log("Location permission granted", .success)
        case .denied, .restricted:
            log("Location permission denied", .warning)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        // iOS < 14 fallback
        locationManagerDidChangeAuthorization(manager)
    }
}

// MARK: - Main screen

struct MainSimulatorView: View {
    /// Owned by the hosting controller, which also feeds it the fullscreen WebView's logs.
    @ObservedObject var console: ConsoleStore

    /// Called when the user taps Launch — the hosting controller presents the
    /// fullscreen WebView so it keeps full control over its own dismissal.
    let onLaunch: (LaunchConfig) -> Void

    // Persisted settings — same UserDefaults keys as the old UIKit screen so
    // existing state migrates seamlessly.
    @AppStorage("themeIndex") private var themeIndex = 0
    @AppStorage("languageIndex") private var languageIndex = 0
    @AppStorage(LoginCredentials.loginKey) private var login = ""

    @State private var consoleFilter: ConsoleFilter = .all
    @State private var autoScroll = true
    @State private var showClearCacheConfirm = false
    @State private var didConfigure = false
    @State private var backendEndpoint: String?
    // The Keychain password, loaded on appear and saved on submit / launch.
    @State private var password = ""

    private let permissions = PermissionsPrimer()

    // Regular on wide screens such as the unfolded iPhone Duo; compact on a phone in portrait
    // and on the folded Duo. All state lives on this view, so switching layouts loses nothing.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        navContainer {
            Group {
                if horizontalSizeClass == .regular {
                    wideLayout
                } else {
                    compactLayout
                }
            }
            .navigationTitle("Freedom Simulator")
        }
        .preferredColorScheme(themeIndex == 1 ? .dark : .light)
        .onAppear(perform: configureIfNeeded)
    }

    // MARK: Layouts

    /// One scrolling column with the Launch button pinned to the bottom.
    private var compactLayout: some View {
        Form {
            // Action-first: pick a target and launch. Reference config lives at the bottom.
            targetSection
            accountSection
            appearanceSection
            consoleSection
            debugSection
            configSection
        }
        .safeAreaInset(edge: .bottom) {
            launchButton
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.bar)
        }
    }

    /// Two halves split at the middle of the screen, which on the unfolded iPhone Duo is the
    /// fold: the settings with Launch under them on one panel, the console on the other. The
    /// console's controls are toolbar items, so the Duo shows them in its vertical system bar
    /// under the status icons and other phones in the navigation bar.
    private var wideLayout: some View {
        GeometryReader { proxy in
            // Halve the whole display rather than the safe area: the Duo's vertical bar makes
            // the side insets unequal, and the fold sits in the middle of the display.
            let insets = proxy.safeAreaInsets
            let half = (insets.leading + proxy.size.width + insets.trailing) / 2
            HStack(alignment: .top, spacing: 0) {
                Form {
                    targetSection
                    accountSection
                    appearanceSection
                    debugSection
                    configSection
                }
                .modifier(SettingsColumnMargins())
                .overlay(alignment: .top) { ListEdgeFade(edge: .top) }
                .modifier(ColumnLaunchButton {
                    // Lines the button up with the cards above it and, at the bottom, with
                    // the console card beside it.
                    launchButton
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, launchBarBottomPadding)
                })
                .frame(width: max(0, half - insets.leading))

                consolePane
            }
        }
        .background(Color(.systemGroupedBackground))
        .modifier(PageColoredNavigationBar())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) { consoleActions }
        }
    }

    // MARK: Sections

    private var configSection: some View {
        Section {
            infoRow("Environment", environmentName)
            infoRow("Endpoint", endpointDisplay)
            infoRow("Authorization", "hermes login")
            infoRow("Account", credentials.isComplete ? credentials.login : "Missing")
            infoRow("Build", buildString)
        } header: {
            Text("Configuration")
        } footer: {
            Text("Reference only. authorize() POSTs the account's login and password to hermes /api/auth/login.")
        }
    }

    private var targetSection: some View {
        Section {
            infoRow("Mini app", URL(string: baseURLString)?.host ?? baseURLString)
        } header: {
            Text("Target")
        } footer: {
            Text(launchURL?.absoluteString ?? "Invalid URL")
                .font(.footnote.monospaced())
                .foregroundStyle(launchURL == nil ? Color.red : Color.secondary)
        }
    }

    private var accountSection: some View {
        Section {
            TextField("Login", text: $login)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .onSubmit { PasswordStore.save(password) }
        } header: {
            Text("Account")
        } footer: {
            Text("authorize() signs this account in at hermes; the token carries the account's own IIN, phone and name. The password stays in the Keychain.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: $themeIndex) {
                Text("Light").tag(0)
                Text("Dark").tag(1)
            }
            .pickerStyle(.segmented)

            Picker("Language", selection: $languageIndex) {
                Text("🇰🇿 KK").tag(0)
                Text("🇷🇺 RU").tag(1)
                Text("🇬🇧 EN").tag(2)
            }
            .pickerStyle(.segmented)
        }
    }

    private var consoleSection: some View {
        Section {
            consoleLog
                .frame(height: 280)
        } header: {
            consoleHeader
        }
    }

    /// The console as a card of its own beside the settings, filling the column's height.
    /// Its controls live in the toolbar (see `wideLayout`).
    private var consolePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Console")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)

            consoleLog
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(.top, 10)
        .padding(.bottom, 16)
        .padding(.horizontal, 20)
    }

    private var consoleHeader: some View {
        HStack {
            Text("Console")
            Spacer()
            consoleToolbar
        }
        .textCase(nil)
    }

    private var consoleLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredEntries) { entry in
                        Text("[\(timeString(entry.date))] \(entry.type.prefix) \(entry.message)")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(entry.type.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(entry.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .textSelection(.enabled)
            // The log is rebuilt when the layout switches (fold / unfold): land on the newest line.
            .onAppear { scrollToNewest(proxy, animated: false) }
            .onChange(of: filteredEntries.count) { _ in
                scrollToNewest(proxy, animated: true)
            }
        }
    }

    private func scrollToNewest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard autoScroll, let last = filteredEntries.last else { return }
        if animated {
            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
        } else {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    /// The console controls in a row, for the console's section header in the compact layout.
    private var consoleToolbar: some View {
        HStack(spacing: 18) {
            consoleActions
        }
        .labelStyle(.iconOnly)
        .imageScale(.large)
        .font(.body)
    }

    /// The console controls as separate views, so the wide layout can make each one a toolbar
    /// item. They carry titles for VoiceOver and for the overflow menu when the bar is short.
    @ViewBuilder
    private var consoleActions: some View {
        Menu {
            Picker("Filter", selection: $consoleFilter) {
                ForEach(ConsoleFilter.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Label("Filter", systemImage: consoleFilter == .all
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }

        Toggle(isOn: $autoScroll) {
            Label("Auto-scroll", systemImage: "arrow.down.to.line")
        }
        .toggleStyle(.button)

        Button { copyLog() } label: { Label("Copy log", systemImage: "doc.on.doc") }

        if #available(iOS 16.0, *) {
            ShareLink(item: console.plainText(filter: consoleFilter)) {
                Label("Share log", systemImage: "square.and.arrow.up")
            }
        }

        Button(role: .destructive) { console.clear() } label: {
            Label("Clear log", systemImage: "trash")
        }
    }

    private var debugSection: some View {
        Section {
            Button(role: .destructive) {
                showClearCacheConfirm = true
            } label: {
                Label("Clear auth cache", systemImage: "trash")
            }
            .confirmationDialog("Clear WebView cookies and localStorage?",
                                isPresented: $showClearCacheConfirm,
                                titleVisibility: .visible) {
                Button("Clear", role: .destructive) { clearAuthCache() }
                Button("Cancel", role: .cancel) {}
            }
        } header: {
            Text("Debug")
        } footer: {
            Text("Wipes WebView cookies/localStorage so the web app re-runs authorize() from scratch (e.g. after switching account).")
        }
    }

    // MARK: Launch bar (pinned)

    private var launchButton: some View {
        Button(action: launch) {
            VStack(spacing: 2) {
                Label("Launch", systemImage: "play.fill")
                    .font(.headline)
                Text(launchSubtitle)
                    .font(.caption)
                    .opacity(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .modifier(LaunchButtonStyle())
        .disabled(launchURL == nil || !credentials.isComplete)
    }

    // MARK: Derived values

    private var filteredEntries: [ConsoleEntry] {
        console.entries.filter { consoleFilter.includes($0.type) }
    }

    private var languageCode: String {
        ["kk", "ru", "en"][min(max(languageIndex, 0), 2)]
    }

    private var themeCode: String { themeIndex == 1 ? "dark" : "light" }

    private var credentials: LoginCredentials { LoginCredentials(login: login, password: password) }

    private var baseURLString: String { AppConfig.miniAppURL }

    private var launchURL: URL? {
        URL(string: "\(baseURLString)?theme=\(themeCode)&language=\(languageCode)")
    }

    private var launchSubtitle: String {
        let host = URL(string: baseURLString)?.host ?? baseURLString
        let account = login.isEmpty ? "no account" : login
        return "\(account) · \(host) · \(themeCode) · \(languageCode)"
    }

    private var environmentName: String {
        let cfg = AppConfig.shared
        return cfg.isProduction ? "Production" : cfg.isStaging ? "Staging" : "Development"
    }

    private var endpointDisplay: String {
        let endpoint = backendEndpoint ?? AppConfig.shared.apiEndpoint
        if endpoint.isEmpty { return "—" }
        return URL(string: endpoint)?.host ?? endpoint
    }

    private var buildString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Actions

    private func configureIfNeeded() {
        guard !didConfigure else { return }
        didConfigure = true

        AppConfig.shared.printConfig()
        password = PasswordStore.read() ?? ""
        resolveBackend()
        permissions.prime(console: console)

        console.log("🚀 Freedom WebView Simulator (iOS) Ready", type: .success)
        console.log("Pick a target and tap Launch to test your app", type: .info)
    }

    /// Resolves the effective login endpoint: scheme env var, then xcconfig, then saved
    /// defaults — so a stale saved endpoint (e.g. the old generate-token host) can't override
    /// the build config. Persists the result for later launches (mirrors the old flow).
    private func resolveBackend() {
        let defaults = UserDefaults.standard
        let envEndpoint = ProcessInfo.processInfo.environment["FREEDOM_API_ENDPOINT"]
        let savedEndpoint = defaults.string(forKey: "apiEndpoint")

        let cfg = AppConfig.shared
        func firstNonEmpty(_ values: String?...) -> String? {
            values.first { $0?.isEmpty == false } ?? nil
        }
        backendEndpoint = firstNonEmpty(envEndpoint, cfg.apiEndpoint, savedEndpoint)

        if let envEndpoint, !envEndpoint.isEmpty { defaults.set(envEndpoint, forKey: "apiEndpoint") }
        if !cfg.apiEndpoint.isEmpty { defaults.set(cfg.apiEndpoint, forKey: "apiEndpoint") }
        // The shared generate-token key is gone with the flow it served.
        defaults.removeObject(forKey: "apiKey")

        if !credentials.isComplete {
            console.log("ℹ️ Enter your hermes login and password under Account to launch", type: .warning)
        }
        console.log("✅ Freedom bridge configured", type: .success)
    }

    private func launch() {
        guard let url = launchURL else {
            console.log("❌ Invalid URL: \(baseURLString)", type: .error)
            return
        }
        guard credentials.isComplete else {
            console.log("❌ Enter your hermes login and password under Account", type: .error)
            return
        }
        PasswordStore.save(password)
        warnIfInsecure(url)
        console.log("🌐 Presenting fullscreen: \(url.absoluteString)", type: .info)
        console.log("🎨 Theme: \(themeCode) · 🌍 Language: \(languageCode)", type: .info)
        console.log("👤 Account: \(credentials.login)", type: .info)
        onLaunch(LaunchConfig(url: url, endpoint: backendEndpoint, credentials: credentials))
    }

    private func clearAuthCache() {
        console.log("🧹 Clearing auth cache…", type: .info)
        // WebView data (cookies / localStorage) that may hold a web-side session.
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {
            self.console.log("✅ Auth cache cleared (WebView data)", type: .success)
        }
    }

    private func copyLog() {
        UIPasteboard.general.string = console.plainText(filter: consoleFilter)
        console.log("📋 Console copied to clipboard", type: .info)
    }

    private func warnIfInsecure(_ url: URL) {
        let host = url.host?.lowercased()
        let isLocalhost = host == "localhost" || host == "127.0.0.1"
        if url.scheme?.lowercased() == "http" && !isLocalhost {
            console.log("Microphone APIs require HTTPS in WKWebView. Loaded URL is \(url.absoluteString). navigator.mediaDevices will be unavailable.", type: .warning)
        }
    }

    private func timeString(_ date: Date) -> String {
        ConsoleStore.timestampFormatter.string(from: date)
    }

    // MARK: Helpers

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    /// NavigationStack where available, a stack-style NavigationView below iOS 16.
    @ViewBuilder
    private func navContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 16.0, *) {
            NavigationStack {
                content()
            }
        } else {
            NavigationView {
                content()
            }
            .navigationViewStyle(.stack)
        }
    }
}

/// A 20 pt margin between the settings cards and the middle of the screen, matching the
/// console card's on the other side, so the gap between the columns sits evenly on the fold.
/// Left alone, the Form drops this margin on the unfolded iPhone Duo and its cards run into
/// the fold. Only the trailing edge: the leading one keeps the system margin, which also
/// clears a leading safe area inset such as the Dynamic Island in landscape.
private struct SettingsColumnMargins: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentMargins(.trailing, 20, for: .scrollContent)
        } else {
            content
        }
    }
}

/// A short fade at one end of the settings list in the two-column layout, so the cards run out
/// softly under the navigation bar and at the Launch button instead of being cut off by a line.
private struct ListEdgeFade: View {
    let edge: VerticalEdge

    var body: some View {
        let page = Color(.systemGroupedBackground)
        let outer: UnitPoint = edge == .top ? .top : .bottom
        let inner: UnitPoint = edge == .top ? .bottom : .top
        LinearGradient(colors: [page, page.opacity(0)], startPoint: outer, endPoint: inner)
            .frame(height: 16)
            .allowsHitTesting(false)
    }
}

/// The two-column layout's padding under the Launch button. It lines the button's bottom up with
/// the console card's, and below the button the page is solid.
private let launchBarBottomPadding: CGFloat = 16

/// Pins the Launch button to the bottom of the settings column in the two-column layout, with no
/// bar behind it: a bar would end mid-screen at the column's edge as a box with hard edges.
/// On iOS 26+ the button floats as glass and the list scrolls on under it. Behind the button the
/// cards fade into the page, so they dissolve under the glass instead of showing below it.
/// Earlier systems have no glass, so there the button sits under the list.
private struct ColumnLaunchButton<Bar: View>: ViewModifier {
    @ViewBuilder var bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            let page = Color(.systemGroupedBackground)
            content.safeAreaBar(edge: .bottom) {
                bar()
                    .background {
                        VStack(spacing: 0) {
                            // From clear a little above the button to the page at its bottom edge.
                            LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .bottom)
                            // Below the button, down to the bottom of the screen.
                            page.frame(height: launchBarBottomPadding)
                                .background(page.ignoresSafeArea(edges: .bottom))
                        }
                        .padding(.top, -20)
                    }
            }
        } else {
            VStack(spacing: 0) {
                content.overlay(alignment: .bottom) { ListEdgeFade(edge: .bottom) }
                bar()
            }
        }
    }
}

/// Gives the navigation bar of the two-column layout the page's colour across the whole width.
/// Otherwise iOS shades the bar only behind the scrolled settings list: a box over that column
/// that ends with a hard edge in the middle of the screen.
private struct PageColoredNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .toolbarBackground(Color(.systemGroupedBackground), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        } else {
            content
        }
    }
}

/// Liquid Glass launch button on iOS 26+, bordered-prominent fallback below.
private struct LaunchButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).controlSize(.large)
        } else {
            content.buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}

// MARK: - Hosting controller

/// Hosts `MainSimulatorView` and presents the UIKit fullscreen WebView so the
/// controller keeps full ownership of its present/dismiss lifecycle.
final class MainSimulatorHostingController: UIViewController {
    private let console = ConsoleStore()

    override func viewDidLoad() {
        super.viewDidLoad()

        let root = MainSimulatorView(console: console, onLaunch: { [weak self] config in
            self?.presentFullscreen(config)
        })
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func presentFullscreen(_ config: LaunchConfig) {
        let vc = FullscreenWebViewController(
            initialURL: config.url,
            apiEndpoint: config.endpoint,
            credentials: config.credentials
        )
        vc.onLog = { [weak console] message, type in
            DispatchQueue.main.async { console?.log(message, type: type) }
        }
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .coverVertical
        present(vc, animated: true)
    }
}
