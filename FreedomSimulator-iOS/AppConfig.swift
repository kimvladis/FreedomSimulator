import Foundation

struct AppConfig {
    static let shared = AppConfig()
    
    private init() {}
    
    /// Reads configuration from Info.plist
    private func infoPlistValue(for key: String) -> String? {
        return Bundle.main.infoDictionary?[key] as? String
    }
    
    /// API Endpoint from .xcconfig
    var apiEndpoint: String {
        return infoPlistValue(for: "FreedomAPIEndpoint") ?? ""
    }
    
    /// API Key from .xcconfig
    var apiKey: String {
        return infoPlistValue(for: "FreedomAPIKey") ?? ""
    }
    
    /// Use Native Fetch flag from .xcconfig
    var useNativeFetch: Bool {
        let value = infoPlistValue(for: "FreedomUseNativeFetch") ?? "false"
        return value.lowercased() == "true"
    }

    /// Telegram bot username from .xcconfig (without leading @)
    var telegramBotUsername: String {
        return infoPlistValue(for: "TelegramBotUsername") ?? ""
    }

    /// Telegram auth enabled flag (.xcconfig, overridable via `telegramAuthEnabled` UserDefaults key)
    var telegramAuthEnabled: Bool {
        if let override = UserDefaults.standard.object(forKey: "telegramAuthEnabled") as? Bool {
            return override
        }
        return (infoPlistValue(for: "TelegramAuthEnabled") ?? "false").lowercased() == "true"
    }

    /// Whether the Telegram auth flow actually engages: enabled AND a bot username is configured.
    /// Matches the routing guard in FreedomBridge.nativeFetchToken.
    var telegramAuthActive: Bool {
        return telegramAuthEnabled && !telegramBotUsername.isEmpty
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
        print("   Use Native Fetch: \(useNativeFetch)")
        print("   API Key: \(apiKey.prefix(10))***")
    }
}
