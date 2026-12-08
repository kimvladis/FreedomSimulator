import Foundation
import WebKit

// Platform-agnostic logging types to be used by both macOS and iOS implementations
enum FreedomLogType {
    case info, success, error, warning
}

protocol FreedomBridgeDelegate: AnyObject {
    func logToConsole(_ message: String, type: FreedomLogType)
}

class FreedomBridge {
    
    // Platform identifier
    private var platformName: String {
        #if os(iOS)
        return "iOS"
        #else
        return "macOS"
        #endif
    }

    // Configuration
    private var apiEndpoint: String = AppConfig.defaultTokenEndpoint
    // The hermes account authorize() signs in with (login + password from the main screen).
    private var credentials: LoginCredentials = .empty

    private let contactsSearchService = ContactsSearchService()

    weak var delegate: FreedomBridgeDelegate?

    init() {
        print("🔗 FreedomBridge initialized")
        // Optionally seed API endpoint from environment variable FREEDOM_API_ENDPOINT
        if let ep = ProcessInfo.processInfo.environment["FREEDOM_API_ENDPOINT"], !ep.isEmpty {
            self.apiEndpoint = ep
        }
    }

    func updateConfig(apiEndpoint: String? = nil, credentials: LoginCredentials? = nil) {
        if let ep = apiEndpoint, !ep.isEmpty { self.apiEndpoint = ep }
        if let credentials = credentials { self.credentials = credentials }
        let login = self.credentials.login.isEmpty ? "(none)" : self.credentials.login
        delegate?.logToConsole("🔧 Updated config: endpoint=\(self.apiEndpoint), login=\(login)", type: .info)
    }

    // Delegate to trust self-signed localhost certificates for native URLSession
    class LocalhostTrustDelegate: NSObject, @preconcurrency URLSessionDelegate {
        let allowedHost: String
        init(allowedHost: String) { self.allowedHost = allowedHost }
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               challenge.protectionSpace.host == allowedHost,
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }
    }
    
    // Generate the JavaScript that will be injected
    func getFreedomMockScript() -> String {
        return """
        (function() {
            console.log('🚀 Freedom Mock Script Loading...');
            
            // Configuration from native side
            // The account's password never reaches the page: native signs in.
            const mockConfig = {
                apiEndpoint: '\(apiEndpoint)'
            };

            // Native logging bridge
            function nativeLog(message, level = 'info') {
                try {
                    webkit.messageHandlers.freedomLog.postMessage({
                        message: message,
                        level: level,
                        timestamp: Date.now()
                    });
                } catch(e) {
                    console.log('[Freedom Mock] ' + message);
                }
            }
            
            // Promise resolution glue for native-side fetch
            const nativeFetch = {
                nextId: 1,
                pending: {},
                resolve: function(id, token) {
                    const p = this.pending[id];
                    if (p) { delete this.pending[id]; p.resolve(token); }
                },
                reject: function(id, message) {
                    const p = this.pending[id];
                    if (p) { delete this.pending[id]; p.reject(new Error(message || 'Native fetch failed')); }
                }
            };
            window.__FREEDOM_NATIVE_FETCH_INTERNAL__ = nativeFetch;
            
            // Create window.FreedomApp
            const __freedomAppImpl = {
                authorize: function() {
                    nativeLog('FreedomApp.authorize() called', 'info');

                    // Authorization goes through the native side: it signs the account in at
                    // hermes /api/auth/login (URLSession, so no CORS) and resolves this Promise with the token.
                    const endpoint = mockConfig.apiEndpoint || '';
                    const headers = { 'Accept': 'application/json' };
                    const id = 'req_' + nativeFetch.nextId++;
                    nativeLog('Requesting native token fetch (id=' + id + ')', 'info');
                    return new Promise(function(resolve, reject) {
                        nativeFetch.pending[id] = { resolve, reject };
                        try {
                            window.webkit.messageHandlers.freedomNative.postMessage({
                                action: 'fetchToken',
                                id: id,
                                endpoint: endpoint,
                                headers: headers
                            });
                        } catch (e) {
                            delete nativeFetch.pending[id];
                            reject(e);
                        }
                    }).then(function(token) {
                        try { if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthSuccess === 'function') { window.FreedomWebApp.onAuthSuccess(token); } } catch(e) { nativeLog('Error calling onAuthSuccess: ' + e.message, 'warning'); }
                        return token;
                    }).catch(function(err) {
                        try { if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') { window.FreedomWebApp.onAuthError(); } } catch(e) { nativeLog('Error calling onAuthError: ' + e.message, 'warning'); }
                        nativeLog('Native token fetch failed: ' + err.message, 'error');
                        throw err;
                    });
                },
                
                backToApp: function() {
                    nativeLog('FreedomApp.backToApp() called', 'info');
                    try {
                        window.webkit.messageHandlers.freedomNative.postMessage({
                            action: 'backToApp',
                            timestamp: Date.now()
                        });
                    } catch (e) {
                        // no-op if not on iOS
                    }
                },
                
                closeSplashScreen: function() {
                    nativeLog('FreedomApp.closeSplashScreen() called', 'info');
                    try {
                        window.webkit.messageHandlers.freedomNative.postMessage({
                            action: 'closeSplashScreen',
                            timestamp: Date.now()
                        });
                    } catch (e) {
                        nativeLog('closeSplashScreen bridge not available: ' + e.message, 'warning');
                    }
                },
                
                dynamicApi: function(method, url, headers, postData) {
                    nativeLog('FreedomApp.dynamicApi() called: ' + method + ' ' + url, 'info');
                    try {
                        window.webkit.messageHandlers.freedomNative.postMessage({
                            action: 'dynamicApi',
                            method: method,
                            url: url,
                            headers: headers || {},
                            postData: postData || null,
                            timestamp: Date.now()
                        });
                    } catch (e) {
                        nativeLog('dynamicApi bridge not available: ' + e.message, 'warning');
                    }
                },

                searchContacts: function(text) {
                    nativeLog('FreedomApp.searchContacts() called', 'info');
                    // No try/catch: if the bridge is missing, the throw lets the web app drop its
                    // pending request instead of waiting for an onContactsResult that never comes.
                    window.webkit.messageHandlers.freedomNative.postMessage({
                        action: 'searchContacts',
                        text: text == null ? '' : String(text),
                        timestamp: Date.now()
                    });
                }
            };
            // Merge with existing FreedomApp if page defines it later/earlier
            window.FreedomApp = Object.assign(window.FreedomApp || {}, __freedomAppImpl);
            // Ensure our APIs remain available if page code overwrites FreedomApp later
            function __ensureFreedomAppAPIs() {
                if (!window.FreedomApp) window.FreedomApp = {};
                ['authorize','backToApp','closeSplashScreen','dynamicApi','searchContacts'].forEach(function(k){
                    if (typeof window.FreedomApp[k] !== 'function') {
                        window.FreedomApp[k] = __freedomAppImpl[k];
                    }
                });
            }
            __ensureFreedomAppAPIs();
            // Poll less frequently — 1s pegged the JS thread on the simulator
            const __freedomAppReattach = setInterval(__ensureFreedomAppAPIs, 5000);
            window.addEventListener('beforeunload', function(){ try { clearInterval(__freedomAppReattach); } catch(_) {} });
            
            // Create window.FreedomWebApp callbacks
            window.FreedomWebApp = {
                onAuthSuccess: function(token) {
                    nativeLog('FreedomWebApp.onAuthSuccess called with: ' + (token ? token.substring(0, 50) + '...' : 'null'), 'success');
                    
                    // Dispatch custom event for app integration
                    try {
                        const event = new CustomEvent('freedomnative#authsuccess', { 
                            detail: token 
                        });
                        window.dispatchEvent(event);
                        nativeLog('Dispatched freedomnative#authsuccess event', 'info');
                    } catch(e) {
                        nativeLog('Failed to dispatch custom event: ' + e.message, 'warning');
                    }
                },
                
                onAuthError: function() {
                    nativeLog('FreedomWebApp.onAuthError called', 'error');
                },
                
                onAuthDismissed: function() {
                    nativeLog('FreedomWebApp.onAuthDismissed called', 'warning');
                },
                
                dynamicApiResult: function(result) {
                    try {
                        nativeLog('FreedomWebApp.dynamicApiResult called (' + (typeof result) + ')', 'info');
                    } catch(e) {}
                },

                onContactsResult: function(contacts) {
                    try {
                        nativeLog('FreedomWebApp.onContactsResult called (' + (Array.isArray(contacts) ? contacts.length + ' contacts' : typeof contacts) + ')', 'info');
                    } catch(e) {}
                }
            };
            
            // Mark that the Freedom mock is ready
            window.__FREEDOM_MOCK_SIMULATOR__ = true;
            window.__FREEDOM_MOCK_CONFIG__ = mockConfig;
            
            // Log successful initialization
            nativeLog('✅ Freedom Mock initialized successfully!', 'success');
            nativeLog('Available: window.FreedomApp, window.FreedomWebApp', 'info');
            nativeLog('Config: ' + JSON.stringify(mockConfig), 'info');
            
            // Notify that mock is ready
            document.addEventListener('DOMContentLoaded', function() {
                nativeLog('DOM loaded - Freedom mock ready for use', 'success');
                
                // Test that mock is accessible
                if (typeof window.FreedomApp !== 'undefined') {
                    nativeLog('✓ window.FreedomApp is accessible', 'success');
                } else {
                    nativeLog('✗ window.FreedomApp is not accessible', 'error');
                }
            });
            
            // Also check immediately in case DOM is already loaded
            if (document.readyState === 'complete' || document.readyState === 'interactive') {
                nativeLog('DOM already ready - Freedom mock available', 'success');
            }
            
            console.log('✅ Freedom Mock Script Loaded Successfully');
            
        })();
        """
    }
    
    // Native-side token fetch using URLSession (bypasses WebView/CORS): POST the account's
    // { login, password } to hermes /api/auth/login (FAIA-1865). The web mini-app just awaits
    // the authorize() Promise, which the caller resolves with the token.
    func nativeFetchToken(overrideEndpoint: String? = nil, overrideHeaders: [String: String]? = nil, completion: @escaping (Result<String, Error>) -> Void) {
        func fail(_ code: Int, _ message: String) {
            delegate?.logToConsole("❌ Token fetch failed: \(message)", type: .error)
            completion(.failure(NSError(domain: "FreedomNative", code: code, userInfo: [NSLocalizedDescriptionKey: message])))
        }

        let endpointStr = (overrideEndpoint?.isEmpty == false ? overrideEndpoint! : self.apiEndpoint)
        guard let url = URL(string: endpointStr) else {
            fail(-1002, "Invalid endpoint URL"); return
        }

        // Merge headers, giving priority to overrides (the JS side sends Accept).
        var headers: [String: String] = [
            "Accept": "application/json",
            "Content-Type": "application/json"
        ]
        if let overrideHeaders = overrideHeaders {
            headers.merge(overrideHeaders.filter { !$0.value.isEmpty }) { _, new in new }
        }
        guard credentials.isComplete else {
            fail(-1003, "Missing login or password (fill them in on the main screen)"); return
        }
        let login = credentials.tokenRequestBody["login"] ?? ""

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = try? JSONSerialization.data(withJSONObject: credentials.tokenRequestBody, options: [])

        delegate?.logToConsole("🔐 Signing in as \(login) → \(endpointStr)", type: .info)

        let start = Date()
        // Use a trusting session for localhost to support self-signed certs during development
        let session: URLSession = {
            if let host = url.host, host == "localhost" || host == "127.0.0.1" {
                return URLSession(configuration: .default, delegate: LocalhostTrustDelegate(allowedHost: host), delegateQueue: nil)
            }
            return URLSession.shared
        }()

        session.dataTask(with: request) { data, response, error in
            if let error = error {
                fail(-1004, error.localizedDescription); return
            }
            guard let http = response as? HTTPURLResponse else {
                fail(-1005, "No HTTP response"); return
            }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            guard (200..<300).contains(http.statusCode) else {
                // hermes words its refusals ("Wrong login or password…", 429 with a wait): show them.
                if let d = data, let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let message = json["message"] as? String, !message.isEmpty {
                    fail(http.statusCode, "HTTP \(http.statusCode): \(message)"); return
                }
                fail(http.statusCode, "HTTP \(http.statusCode) \(text.prefix(200))"); return
            }
            let token: String
            if let d = data, let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                // Backend answers { success, token } or { success: false, error, error_code }.
                guard let t = Self.extractToken(json) else {
                    let message = (json["error"] as? String) ?? "No token in response"
                    fail(-1006, message); return
                }
                token = t
            } else {
                // Not JSON: treat a non-empty body as the raw token.
                token = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { fail(-1006, "Empty response"); return }
            }
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            self.delegate?.logToConsole("✅ Signed in as \(login) (\(elapsed)ms)", type: .success)
            completion(.success(token))
        }.resume()
    }

    private static func extractToken(_ json: [String: Any]) -> String? {
        if let t = json["token"] as? String, !t.isEmpty { return t }
        if let t = json["access_token"] as? String, !t.isEmpty { return t }
        if let d = json["data"] as? [String: Any], let t = d["token"] as? String, !t.isEmpty { return t }
        if let r = json["result"] as? [String: Any], let t = r["token"] as? String, !t.isEmpty { return t }
        return nil
    }

    // Native contacts search for window.FreedomApp.searchContacts(text). Always completes on the main
    // queue with a JSON array literal ("[]" on denial/error) to pass to FreedomWebApp.onContactsResult,
    // so the web app's FIFO queue gets exactly one result per call.
    func nativeSearchContacts(text: String, completion: @escaping (String) -> Void) {
        contactsSearchService.search(text: text, logger: { [weak self] message, type in
            self?.delegate?.logToConsole(message, type: type)
        }) { contacts in
            let json = (try? JSONEncoder().encode(contacts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            completion(json)
        }
    }

    // Generic native dynamic API call
    func nativeDynamicApi(method: String, urlString: String, headers: [String: String]?, postData: String?, completion: @escaping (Result<String, Error>) -> Void) {

        // BUNDLED MOCKS - Serve a matching fixture from FreedomSimulator-iOS/Mocks/*.json.
        // These take precedence over the inline mocks below; a miss falls through.
        if let match = MockResponseStore.shared.response(method: method, urlString: urlString, postData: postData) {
            delegate?.logToConsole("🎭 Returning bundled mock for \(match.path)", type: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(match.body))
            }
            return
        }
        // END BUNDLED MOCKS

        // MOCK RESPONSE - Check if URL contains "card" and return mock data
        if urlString.lowercased().contains("card") {
            let mockCardsResponse = """
            [
              {
                "id": 985684533,
                "depId": 3,
                "cardNumber": "4002********1382",
                "idn": "000100000000000000000001083098",
                "balance": 16825.21,
                "icon": "https://betamy.bankffin.kz/static/images/cards/design/F2.png",
                "productName": "Super Card",
                "accounts": [
                  {
                    "id": 47058710,
                    "depId": 3,
                    "iban": "KZ05551B529818671KZT",
                    "balance": 15625.31,
                    "currency": "KZT"
                  },
                  {
                    "id": 47058777,
                    "depId": 3,
                    "iban": "KZ38551B529674232USD",
                    "balance": 0,
                    "currency": "USD"
                  },
                  {
                    "id": 47058835,
                    "depId": 3,
                    "iban": "KZ24551B529672076EUR",
                    "balance": 0,
                    "currency": "EUR"
                  },
                  {
                    "id": 47058898,
                    "depId": 3,
                    "iban": "KZ92551B529671506RUB",
                    "balance": 0,
                    "currency": "RUB"
                  },
                  {
                    "id": 47058970,
                    "depId": 3,
                    "iban": "KZ06551B529566255CNY",
                    "balance": 0,
                    "currency": "CNY"
                  },
                  {
                    "id": 47059026,
                    "depId": 3,
                    "iban": "KZ68551B529563567TRY",
                    "balance": 0,
                    "currency": "TRY"
                  },
                  {
                    "id": 47059067,
                    "depId": 3,
                    "iban": "KZ46551B529563116AED",
                    "balance": 0,
            
                    "currency": "AED"
                  }
                ]
              }
            ]
            """
            delegate?.logToConsole("🎭 Returning mock cards data", type: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(mockCardsResponse))
            }
            return
        }
        // END MOCK RESPONSE

        // MOCK RESPONSE - Phone search for money transfer
        if urlString.lowercased().contains("money-transfer/phone/search") {
            let mockPhoneSearchResponse = """
            {
              "shortName": "Муратали И.",
              "icon": "https://betamy.bankffin.kz/static/icons/banks/KSNVKZKA.png"
            }
            """
            delegate?.logToConsole("🎭 Returning mock phone search data", type: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(mockPhoneSearchResponse))
            }
            return
        }
        // END MOCK RESPONSE

        // MOCK RESPONSE - eGov digital documents
        if urlString.lowercased().contains("egov/digital-documents") {
            let mockDigitalDocsResponse = """
            {
              "type": "DOCUMENTS",
              "blockName": "Мои документы",
              "documents": [
                {
                  "documentType": "IdentityCard",
                  "name": "Удостоверение личности",
                  "documentNumber": "047013347",
                  "documentUrl": "IdentityCard-18e13e5a-bf6f-4367-b5aa-f142f402b839",
                  "fileId": "https://betamy.bankffin.kz/file/file/d5e79379-e9f5-461b-b971-5b23c8b2f9e1",
                  "urlIcon": "https://betamy.bankffin.kz/static/images/digit-docs/IdentityCard.png",
                  "isExpired": false
                },
                {
                  "documentType": "Passport",
                  "name": "Паспорт гражданина РК",
                  "documentNumber": "N13350792",
                  "documentUrl": "Passport-e1e3fdc0-5aa3-45c1-9e41-519b8b27d73f",
                  "fileId": "https://betamy.bankffin.kz/file/file/8ee67f33-3ae8-4cab-a4cd-b24976d4aa58",
                  "urlIcon": "https://betamy.bankffin.kz/static/images/digit-docs/Passport.png",
                  "isExpired": false
                }
              ]
            }
            """
            delegate?.logToConsole("🎭 Returning mock digital documents data", type: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(mockDigitalDocsResponse))
            }
            return
        }
        // END MOCK RESPONSE

        // MOCK RESPONSE - Mobile payment provider lookup
        if urlString.lowercased().contains("payment/mobile") {
            let mockMobilePaymentResponse = """
            {
              "providerId": 431,
              "alias": "Tele2",
              "minAmount": 100,
              "maxAmount": 50000,
              "icon": "https://betamy.bankffin.kz/static/icons/payments/providers/40px/431.png"
            }
            """
            delegate?.logToConsole("🎭 Returning mock mobile payment provider data", type: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(mockMobilePaymentResponse))
            }
            return
        }
        // END MOCK RESPONSE

        guard let url = URL(string: urlString) else {
            completion(.failure(NSError(domain: "FreedomNative", code: -2001, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])) )
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = method.uppercased()
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let headers = headers {
            for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        } else {
            request.setValue("*/*", forHTTPHeaderField: "Accept")
        }
        if let body = postData {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            }
        }

        let session: URLSession = {
            if let host = url.host, host == "localhost" || host == "127.0.0.1" {
                return URLSession(configuration: .default, delegate: LocalhostTrustDelegate(allowedHost: host), delegateQueue: nil)
            }
            return URLSession.shared
        }()

        delegate?.logToConsole("🔎 dynamicApi: \(method.uppercased()) \(urlString)", type: .info)

        session.dataTask(with: request) { data, response, error in
            if let error = error {
                self.delegate?.logToConsole("dynamicApi error: \(error.localizedDescription)", type: .error)
                completion(.failure(error))
                return
            }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                self.delegate?.logToConsole("dynamicApi HTTP \(http.statusCode) for \(method) \(urlString)", type: .warning)
                completion(.failure(NSError(domain: "FreedomNative", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])) )
                return
            }
            self.delegate?.logToConsole("✅ dynamicApi success for \(method) \(urlString)", type: .success)
            completion(.success(text))
        }.resume()
    }
}
