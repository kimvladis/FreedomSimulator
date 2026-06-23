import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Drives Telegram-based authentication on the host side.
///
/// Flow: open the Telegram bot (`t.me/<bot>?start=auth_<nonce>`), let the user share their
/// verified phone number to the bot, and poll the backend exchange endpoint until a token is issued.
///
/// It plugs into `FreedomBridge.nativeFetchToken` via the same `Result<String, Error>` completion,
/// so the web mini-app's `window.FreedomApp.authorize()` Promise resolves exactly as before —
/// no JavaScript changes and no redirects inside the WebView. The only difference is that the
/// first authorization may take longer while the user completes the Telegram step.
final class TelegramAuthService {

    struct Config {
        let botUsername: String        // without leading @, e.g. "freedom_auth_bot"
        let statusEndpoint: String     // GET  .../api/auth/telegram/status?telegram_id=<id>
        let exchangeEndpoint: String   // POST .../api/auth/telegram/exchange  { "nonce": ... }
        let apiKey: String
    }

    enum TelegramAuthError: LocalizedError {
        case notConfigured
        case missingApiKey
        case cannotOpenTelegram
        case timedOut

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Telegram auth is not configured"
            case .missingApiKey: return "Missing API key for Telegram exchange"
            case .cannotOpenTelegram: return "Could not open Telegram"
            case .timedOut: return "Telegram authorization timed out"
            }
        }
    }

    typealias Logger = (String, FreedomLogType) -> Void

    // Tunables — match the contract agreed with ai-back.
    private let pollInterval: TimeInterval = 2.0
    private let knownUserTimeout: TimeInterval = 120
    private let newUserTimeout: TimeInterval = 300
    private let tokenExpirySafetyMargin: TimeInterval = 60

    // UserDefaults keys
    private static let cachedTokenKey = "telegramAuthToken"
    private static let cachedTokenExpKey = "telegramAuthTokenExp"
    private static let cachedTelegramIdKey = "telegramAuthTelegramId"

    private let config: Config
    private let defaults: UserDefaults
    private let session: URLSession
    private var logger: Logger?

    // State touched only on the main queue (all callbacks below hop to main).
    private var deadline: Date = .distantPast
    private var finished = false

    init(config: Config, defaults: UserDefaults = .standard) {
        self.config = config
        self.defaults = defaults
        self.session = URLSession(configuration: .default)
    }

    // MARK: - Public entry

    /// Resolves with a backend token, mirroring `FreedomBridge.nativeFetchToken`.
    func authenticate(logger: Logger? = nil, completion: @escaping (Result<String, Error>) -> Void) {
        self.logger = logger

        guard !config.botUsername.isEmpty, !config.exchangeEndpoint.isEmpty else {
            finish(.failure(TelegramAuthError.notConfigured), completion); return
        }
        guard !config.apiKey.isEmpty else {
            finish(.failure(TelegramAuthError.missingApiKey), completion); return
        }

        // 1. Reuse a still-valid cached token → instant, no Telegram round-trip.
        if let token = validCachedToken() {
            log("♻️ Reusing cached Telegram token", .success)
            finish(.success(token), completion); return
        }

        // 2. Pick the timeout based on whether the backend already knows this user.
        let nonce = Self.makeNonce()
        if let telegramId = cachedTelegramId() {
            checkKnown(telegramId: telegramId) { [weak self] known in
                guard let self = self else { return }
                self.startFlow(nonce: nonce,
                               timeout: known ? self.knownUserTimeout : self.newUserTimeout,
                               completion: completion)
            }
        } else {
            // No cached identity → treat as a first-time login.
            startFlow(nonce: nonce, timeout: newUserTimeout, completion: completion)
        }
    }

    // MARK: - Flow

    private func startFlow(nonce: String, timeout: TimeInterval, completion: @escaping (Result<String, Error>) -> Void) {
        deadline = Date().addingTimeInterval(timeout)
        log("🔐 Starting Telegram auth (timeout \(Int(timeout))s)", .info)
        openTelegram(nonce: nonce) { [weak self] opened in
            guard let self = self else { return }
            guard opened else {
                self.finish(.failure(TelegramAuthError.cannotOpenTelegram), completion); return
            }
            self.poll(nonce: nonce, completion: completion)
        }
    }

    private func openTelegram(nonce: String, done: @escaping (Bool) -> Void) {
        let urlString = "https://t.me/\(config.botUsername)?start=auth_\(nonce)"
        guard let url = URL(string: urlString) else { done(false); return }
        #if canImport(UIKit)
        DispatchQueue.main.async {
            // https://t.me link opens the Telegram app if installed, otherwise the web fallback —
            // so no LSApplicationQueriesSchemes / tg:// scheme is required.
            UIApplication.shared.open(url, options: [:]) { [weak self] ok in
                self?.log(ok ? "📲 Opened Telegram bot" : "⚠️ Failed to open Telegram", ok ? .info : .warning)
                done(ok)
            }
        }
        #else
        done(false)
        #endif
    }

    private enum ExchangeOutcome { case token(String); case pending; case failed(Error) }

    private func poll(nonce: String, completion: @escaping (Result<String, Error>) -> Void) {
        if finished { return }
        if Date() >= deadline {
            log("⌛ Telegram auth timed out", .error)
            finish(.failure(TelegramAuthError.timedOut), completion); return
        }
        exchange(nonce: nonce) { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self = self, !self.finished else { return }
                switch outcome {
                case .token(let token):
                    self.cacheToken(token)
                    self.log("✅ Telegram token received", .success)
                    self.finish(.success(token), completion)
                case .pending:
                    self.scheduleNextPoll(nonce: nonce, completion: completion)
                case .failed(let err):
                    // Transient error (network / backend not ready) — keep polling until the deadline.
                    self.log("Telegram exchange retry: \(err.localizedDescription)", .warning)
                    self.scheduleNextPoll(nonce: nonce, completion: completion)
                }
            }
        }
    }

    private func scheduleNextPoll(nonce: String, completion: @escaping (Result<String, Error>) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + pollInterval) { [weak self] in
            self?.poll(nonce: nonce, completion: completion)
        }
    }

    private func exchange(nonce: String, done: @escaping (ExchangeOutcome) -> Void) {
        guard let url = URL(string: config.exchangeEndpoint) else {
            done(.failed(TelegramAuthError.notConfigured)); return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["nonce": nonce], options: [])

        session.dataTask(with: req) { data, response, error in
            if let error = error { done(.failed(error)); return }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                done(.failed(NSError(domain: "TelegramAuth", code: code,
                                     userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"])))
                return
            }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                done(.pending); return
            }
            // Cache telegram_id for future status checks, if the backend echoes it back.
            if let telegramId = json["telegram_id"] {
                self.cacheTelegramId(String(describing: telegramId))
            }
            if let token = Self.extractToken(json) {
                done(.token(token))
            } else {
                done(.pending)
            }
        }.resume()
    }

    private func checkKnown(telegramId: String, done: @escaping (Bool) -> Void) {
        guard !config.statusEndpoint.isEmpty,
              var comps = URLComponents(string: config.statusEndpoint) else {
            done(false); return
        }
        comps.queryItems = (comps.queryItems ?? []) + [URLQueryItem(name: "telegram_id", value: telegramId)]
        guard let url = comps.url else { done(false); return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        session.dataTask(with: req) { data, _, _ in
            var known = false
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                known = (json["known"] as? Bool) ?? false
            }
            DispatchQueue.main.async { done(known) }
        }.resume()
    }

    // MARK: - Caching

    /// Clears any cached token/identity so the next `authenticate()` starts a fresh Telegram flow.
    static func clearCache(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cachedTokenKey)
        defaults.removeObject(forKey: cachedTokenExpKey)
        defaults.removeObject(forKey: cachedTelegramIdKey)
    }

    private func validCachedToken() -> String? {
        guard let token = defaults.string(forKey: Self.cachedTokenKey), !token.isEmpty else { return nil }
        let exp = defaults.double(forKey: Self.cachedTokenExpKey)
        // exp == 0 means we couldn't parse an expiry → don't trust the cache.
        guard exp > 0,
              Date(timeIntervalSince1970: exp).timeIntervalSinceNow > tokenExpirySafetyMargin else { return nil }
        return token
    }

    private func cacheToken(_ token: String) {
        defaults.set(token, forKey: Self.cachedTokenKey)
        defaults.set(Self.jwtExpiry(token) ?? 0, forKey: Self.cachedTokenExpKey)
    }

    private func cachedTelegramId() -> String? {
        let id = defaults.string(forKey: Self.cachedTelegramIdKey)
        return (id?.isEmpty == false) ? id : nil
    }

    private func cacheTelegramId(_ id: String) {
        defaults.set(id, forKey: Self.cachedTelegramIdKey)
    }

    // MARK: - Helpers

    private func finish(_ result: Result<String, Error>, _ completion: @escaping (Result<String, Error>) -> Void) {
        if finished { return }
        finished = true
        completion(result)
    }

    private func log(_ message: String, _ type: FreedomLogType) { logger?(message, type) }

    private static func makeNonce() -> String {
        // UUID is unique and unguessable enough for a one-time, short-TTL handshake.
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static func extractToken(_ json: [String: Any]) -> String? {
        if let t = json["token"] as? String, !t.isEmpty { return t }
        if let t = json["access_token"] as? String, !t.isEmpty { return t }
        if let d = json["data"] as? [String: Any], let t = d["token"] as? String, !t.isEmpty { return t }
        if let r = json["result"] as? [String: Any], let t = r["token"] as? String, !t.isEmpty { return t }
        return nil
    }

    /// Returns the JWT `exp` (seconds since epoch) when the token is a parseable JWT, else nil.
    private static func jwtExpiry(_ token: String) -> Double? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let exp = json["exp"] as? Double { return exp }
        if let exp = json["exp"] as? Int { return Double(exp) }
        return nil
    }
}
