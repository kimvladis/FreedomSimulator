import Foundation

struct AppConfig {
    static let shared = AppConfig()
    
    private init() {}
    
    /// Reads configuration from Info.plist
    private func infoPlistValue(for key: String) -> String? {
        return Bundle.main.infoDictionary?[key] as? String
    }
    
    /// The only web target: the Freedom mini-app. Prod apollo is VPN-only since OPS-66
    /// (miniapp.freedomgpt.kz is closed).
    static let miniAppURL = "https://apollo.int.freedomgpt.kz/"

    /// Token endpoint used when the xcconfig doesn't set FREEDOM_API_ENDPOINT: hermes's
    /// named-account login (FAIA-1865); generate-token has no route outside the cluster.
    static let defaultTokenEndpoint = "https://hermes.int.freedomgpt.kz/api/auth/login"

    /// API Endpoint from .xcconfig (falls back to `defaultTokenEndpoint`)
    var apiEndpoint: String {
        let value = infoPlistValue(for: "FreedomAPIEndpoint") ?? ""
        return value.isEmpty ? AppConfig.defaultTokenEndpoint : value
    }
    
    /// App Display Name from .xcconfig
    var appDisplayName: String {
        return infoPlistValue(for: "CFBundleDisplayName") ?? "Freedom Simulator"
    }
    
    /// Bundle Identifier
    var bundleIdentifier: String {
        return Bundle.main.bundleIdentifier ?? ""
    }
    
    /// Check if running in production
    var isProduction: Bool {
        #if PRODUCTION
        return true
        #else
        return false
        #endif
    }
    
    /// Check if running in staging
    var isStaging: Bool {
        #if STAGING
        return true
        #else
        return false
        #endif
    }
    
    /// Print current configuration (for debugging)
    func printConfig() {
        print("🔧 App Configuration:")
        print("   Environment: \(isProduction ? "Production" : isStaging ? "Staging" : "Development")")
        print("   Display Name: \(appDisplayName)")
        print("   Bundle ID: \(bundleIdentifier)")
        print("   API Endpoint: \(apiEndpoint)")
    }
}
