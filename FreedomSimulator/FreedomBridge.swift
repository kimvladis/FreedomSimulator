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
    private var tokenDelay: Int = 1000
    private var failureRate: Int = 0
    private var tokenFormat: String = "JWT"
    private var apiEndpoint: String = "https://ai-chat.chocodev.kz/api/auth/generate-token"
    private var apiKey: String = ""
    private var useNativeFetch: Bool = false
    
    weak var delegate: FreedomBridgeDelegate?
    
    init() {
        print("🔗 FreedomBridge initialized")
        // Optionally seed API key from environment variable FREEDOM_API_KEY
        if let key = ProcessInfo.processInfo.environment["FREEDOM_API_KEY"], !key.isEmpty {
            self.apiKey = key
        }
        // Optionally seed API endpoint from environment variable FREEDOM_API_ENDPOINT
        if let ep = ProcessInfo.processInfo.environment["FREEDOM_API_ENDPOINT"], !ep.isEmpty {
            self.apiEndpoint = ep
        }
        // Optionally enable native fetch from environment variable FREEDOM_USE_NATIVE_FETCH
        if let nf = ProcessInfo.processInfo.environment["FREEDOM_USE_NATIVE_FETCH"], !nf.isEmpty {
            let v = nf.lowercased()
            self.useNativeFetch = (v == "1" || v == "true" || v == "yes" || v == "on")
        }
    }
    
    func updateConfig(tokenDelay: Int, failureRate: Int, tokenFormat: String, apiEndpoint: String? = nil, apiKey: String? = nil, useNativeFetch: Bool? = nil) {
        self.tokenDelay = tokenDelay
        self.failureRate = failureRate
        self.tokenFormat = tokenFormat
        if let ep = apiEndpoint, !ep.isEmpty { self.apiEndpoint = ep }
        if let key = apiKey, !key.isEmpty { self.apiKey = key }
        if let useNF = useNativeFetch { self.useNativeFetch = useNF }
        let masked = self.apiKey.isEmpty ? "(empty)" : "******"
        delegate?.logToConsole("🔧 Updated config: delay=\(tokenDelay)ms, failure=\(failureRate)%, format=\(tokenFormat), endpoint=\(self.apiEndpoint), apiKey=\(masked), useNativeFetch=\(self.useNativeFetch)", type: .info)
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
            const mockConfig = {
                tokenDelay: \(tokenDelay),
                failureRate: \(failureRate),
                tokenFormat: '\(tokenFormat)',
                tokenTTL: 3600,
                apiEndpoint: '\(apiEndpoint)',
                apiKey: '\(apiKey)',
                useNativeFetch: \(useNativeFetch ? "true" : "false")
            };
            
            // Token generators
            const tokenGenerators = {
                JWT: function() {
                    const header = btoa(JSON.stringify({alg: 'HS256', typ: 'JWT'}));
                    const payload = btoa(JSON.stringify({
                        sub: 'simulator-user-' + Date.now(),
                        iat: Math.floor(Date.now() / 1000),
                        exp: Math.floor(Date.now() / 1000) + mockConfig.tokenTTL,
                        freedom_simulator: true,
                        platform: '\(platformName)'
                    }));
                    const signature = 'simulator-sig-' + Math.random().toString(36).substr(2, 16);
                    return header + '.' + payload + '.' + signature;
                },
                
                Simple: function() {
                    return 'freedom_sim_' + Date.now() + '_' + Math.random().toString(36).substr(2, 9);
                },
                
                UUID: function() {
                    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) {
                        const r = Math.random() * 16 | 0;
                        const v = c == 'x' ? r : (r & 0x3 | 0x8);
                        return v.toString(16);
                    });
                }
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
                    
                    // Check failure rate
                    const shouldFail = Math.random() * 100 < mockConfig.failureRate;
                    if (shouldFail) {
                        nativeLog('Simulating authorization failure', 'error');
                        try {
                            if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') {
                                window.FreedomWebApp.onAuthError();
                            }
                        } catch(e) {
                            nativeLog('Error calling onAuthError: ' + e.message, 'warning');
                        }
                        throw new Error('Freedom authorization failed (simulated)');
                    }

                    const endpoint = mockConfig.apiEndpoint || 'https://ai-chat.chocodev.kz/api/auth/generate-token';
                    const headers = { 'x-api-key': mockConfig.apiKey, 'Accept': 'application/json' };
                    if (!headers['x-api-key']) {
                        nativeLog('Missing API key for token fetch. Set mockConfig.apiKey.', 'error');
                        try { if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') { window.FreedomWebApp.onAuthError(); } } catch(e) {}
                        throw new Error('Missing API key');
                    }

                    if (mockConfig.useNativeFetch) {
                        // Ask native app to fetch the token and return a Promise
                        const id = 'req_' + nativeFetch.nextId++;
                        nativeLog('Requesting native token fetch (id=' + id + ')', 'info');
                        return new Promise(function(resolve, reject) {
                            nativeFetch.pending[id] = { resolve, reject };
                            try {
                                window.webkit.messageHandlers.freedomNative.postMessage({
                                    action: 'fetchToken',
                                    id: id,
                                    endpoint: endpoint,
                                    headers: headers,
                                    delay: mockConfig.tokenDelay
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
                    }

                    nativeLog('Fetching token from backend...', 'info');

                    const fetchPromise = fetch(endpoint, {
                        method: 'GET',
                        headers: headers,
                        credentials: 'omit',
                        cache: 'no-store'
                    }).then(function(resp) {
                        if (!resp.ok) { throw new Error('HTTP ' + resp.status); }
                        return resp.text();
                    }).then(function(text) {
                        let token = text;
                        try {
                            const json = JSON.parse(text);
                            token = json.token || json.access_token || (json.data && json.data.token) || (json.result && json.result.token) || text;
                        } catch(_) {
                            // Not JSON; assume raw token string
                        }
                        nativeLog('Received token from backend: ' + (token ? token.substring(0, 50) + '...' : 'null'), 'success');
                        return token;
                    });

                    if (mockConfig.tokenDelay > 0) {
                        nativeLog('Applying additional delay of ' + mockConfig.tokenDelay + 'ms', 'info');
                        return fetchPromise.then(function(token) {
                            return new Promise(function(resolve) {
                                setTimeout(function() {
                                    try {
                                        if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthSuccess === 'function') {
                                            window.FreedomWebApp.onAuthSuccess(token);
                                        }
                                    } catch(e) {
                                        nativeLog('Error calling onAuthSuccess: ' + e.message, 'warning');
                                    }
                                    resolve(token);
                                }, mockConfig.tokenDelay);
                            });
                        }).catch(function(err) {
                            try { if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') { window.FreedomWebApp.onAuthError(); } } catch(e) { nativeLog('Error calling onAuthError: ' + e.message, 'warning'); }
                            nativeLog('Token fetch failed: ' + err.message, 'error');
                            throw err;
                        });
                    } else {
                        return fetchPromise.then(function(token) {
                            try {
                                if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthSuccess === 'function') {
                                    window.FreedomWebApp.onAuthSuccess(token);
                                }
                            } catch(e) {
                                nativeLog('Error calling onAuthSuccess: ' + e.message, 'warning');
                            }
                            return token;
                        }).catch(function(err) {
                            try { if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') { window.FreedomWebApp.onAuthError(); } } catch(e) { nativeLog('Error calling onAuthError: ' + e.message, 'warning'); }
                            nativeLog('Token fetch failed: ' + err.message, 'error');
                            throw err;
                        });
                    }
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
                    // Dummy implementation for simulator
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
                }
            };
            // Merge with existing FreedomApp if page defines it later/earlier
            window.FreedomApp = Object.assign(window.FreedomApp || {}, __freedomAppImpl);
            // Ensure our APIs remain available if page code overwrites FreedomApp later
            function __ensureFreedomAppAPIs() {
                if (!window.FreedomApp) window.FreedomApp = {};
                ['authorize','backToApp','closeSplashScreen','dynamicApi'].forEach(function(k){
                    if (typeof window.FreedomApp[k] !== 'function') {
                        window.FreedomApp[k] = __freedomAppImpl[k];
                    }
                });
            }
            __ensureFreedomAppAPIs();
            const __freedomAppReattach = setInterval(__ensureFreedomAppAPIs, 1000);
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
    
    // Helper method to create different token types from Swift side
    func generateToken(format: String) -> String {
        let timestamp = Int(Date().timeIntervalSince1970)
        
        switch format.uppercased() {
        case "JWT":
            let header = ["alg": "HS256", "typ": "JWT"]
            let payload = [
                "sub": "native-user-\(timestamp)",
                "iat": timestamp,
                "exp": timestamp + 3600,
                "freedom_simulator": true,
                "platform": "\(platformName)-native"
            ] as [String : Any]
            
            guard let headerData = try? JSONSerialization.data(withJSONObject: header),
                  let payloadData = try? JSONSerialization.data(withJSONObject: payload) else {
                return "invalid-jwt-token"
            }
            
            let headerB64 = headerData.base64EncodedString()
            let payloadB64 = payloadData.base64EncodedString()
            let signature = "native-sig-\(UUID().uuidString.prefix(16))"
            
            return "\(headerB64).\(payloadB64).\(signature)"
            
        case "UUID":
            return UUID().uuidString
            
        default: // Simple
            return "freedom_native_\(timestamp)_\(UUID().uuidString.prefix(8))"
        }
    }
    
    // Method to update configuration dynamically via JavaScript
    func injectConfigUpdate(into webView: WKWebView, completion: @escaping (Bool) -> Void) {
        let script = """
        if (window.__FREEDOM_MOCK_CONFIG__) {
            window.__FREEDOM_MOCK_CONFIG__.tokenDelay = \(tokenDelay);
            window.__FREEDOM_MOCK_CONFIG__.failureRate = \(failureRate);
            window.__FREEDOM_MOCK_CONFIG__.tokenFormat = '\(tokenFormat)';
            window.__FREEDOM_MOCK_CONFIG__.apiEndpoint = '\(apiEndpoint)';
            window.__FREEDOM_MOCK_CONFIG__.apiKey = '\(apiKey)';
            window.__FREEDOM_MOCK_CONFIG__.useNativeFetch = \(useNativeFetch ? "true" : "false");
            console.log('Updated Freedom mock config:', window.__FREEDOM_MOCK_CONFIG__);
            true;
        } else {
            false;
        }
        """
        
        webView.evaluateJavaScript(script) { result, error in
            completion((result as? Bool) ?? false)
        }
    }
    
    // Method to trigger auth programmatically from native side
    func triggerAuth(in webView: WKWebView, completion: @escaping (String?, Error?) -> Void) {
        let script = """
        (function() {
            if (!window.FreedomApp) {
                throw new Error('FreedomApp not found');
            }
            
            try {
                const result = window.FreedomApp.authorize();
                if (result && typeof result.then === 'function') {
                    // Promise-based flow; native will observe logs/callbacks
                    return 'promise-started';
                } else if (typeof result === 'string') {
                    return result;
                } else if (result == null) {
                    return '';
                } else {
                    return String(result);
                }
            } catch (e) {
                throw e;
            }
        })();
        """
        
        webView.evaluateJavaScript(script) { result, error in
            if let error = error {
                completion(nil, error)
            } else if let token = result as? String {
                completion(token, nil)
            } else {
                completion("unknown-result", nil)
            }
        }
    }
    
    // Native-side token fetch using URLSession (bypasses WebView/CORS)
    func nativeFetchToken(overrideEndpoint: String? = nil, overrideHeaders: [String: String]? = nil, completion: @escaping (Result<String, Error>) -> Void) {
        // Simulate failure rate if configured
        let failRoll = Int.random(in: 0..<100)
        if failRoll < self.failureRate {
            delegate?.logToConsole("Simulating authorization failure (native)", type: .error)
            completion(.failure(NSError(domain: "FreedomNative", code: -1001, userInfo: [NSLocalizedDescriptionKey: "Simulated auth failure"])) )
            return
        }

        let endpointStr = (overrideEndpoint?.isEmpty == false ? overrideEndpoint! : self.apiEndpoint)
        guard let url = URL(string: endpointStr) else {
            completion(.failure(NSError(domain: "FreedomNative", code: -1002, userInfo: [NSLocalizedDescriptionKey: "Invalid endpoint URL"])) )
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Merge headers, giving priority to overrides
        var headers: [String: String] = [
            "x-api-key": self.apiKey,
            "Content-Type": "application/json"
        ]
        if let overrideHeaders = overrideHeaders { headers.merge(overrideHeaders) { _, new in new } }
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }

        // Set JSON body
        let bodyObj: [String: String] = [
            "phone": "77023637253",
            "iin": "910827351299",
            "full_name": "Vladislav"
        ]
        if let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj, options: []) {
            request.httpBody = bodyData
        } else {
            delegate?.logToConsole("Failed to encode request body JSON.", type: .error)
        }

        if (headers["x-api-key"] ?? "").isEmpty {
            delegate?.logToConsole("Missing API key for native token fetch.", type: .error)
            completion(.failure(NSError(domain: "FreedomNative", code: -1003, userInfo: [NSLocalizedDescriptionKey: "Missing API key"])) )
            return
        }

        delegate?.logToConsole("🔎 Native fetching token from: \(endpointStr)", type: .info)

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
                self.delegate?.logToConsole("Native fetch error: \(error.localizedDescription)", type: .error)
                completion(.failure(error))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(NSError(domain: "FreedomNative", code: -1004, userInfo: [NSLocalizedDescriptionKey: "No HTTP response"])) )
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                self.delegate?.logToConsole("HTTP \(http.statusCode) from native fetch", type: .error)
                completion(.failure(NSError(domain: "FreedomNative", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])) )
                return
            }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            var token = text
            if let d = data {
                do {
                    let json = try JSONSerialization.jsonObject(with: d, options: [])
                    if let dict = json as? [String: Any] {
                        if let t = dict["token"] as? String { token = t }
                        else if let t = dict["access_token"] as? String { token = t }
                        else if let dataObj = dict["data"] as? [String: Any], let t = dataObj["token"] as? String { token = t }
                        else if let resultObj = dict["result"] as? [String: Any], let t = resultObj["token"] as? String { token = t }
                    }
                } catch {
                    // Not JSON, keep raw text
                }
            }
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            self.delegate?.logToConsole("✅ Native received token (\(elapsed)ms)", type: .success)

            // Apply optional token delay
            let delayMs = self.tokenDelay
            if delayMs > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
                    completion(.success(token))
                }
            } else {
                completion(.success(token))
            }
        }.resume()
    }

    // Generic native dynamic API call
    func nativeDynamicApi(method: String, urlString: String, headers: [String: String]?, postData: String?, completion: @escaping (Result<String, Error>) -> Void) {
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

// Extension to provide ready-to-use scripts
extension FreedomBridge {
    
    // Get a minimal version of the script for quick testing
    func getMinimalMockScript() -> String {
        return """
        console.log('🔧 Minimal Freedom Mock Loading...');
        
        window.FreedomApp = {
            authorize: () => 'minimal-test-token-' + Date.now(),
            closeSplashScreen: () => console.log('FreedomApp.closeSplashScreen() called (minimal)')
        };
        
        window.FreedomWebApp = {
            onAuthSuccess: (token) => console.log('Auth success:', token),
            onAuthError: () => console.log('Auth error'),
            onAuthDismissed: () => console.log('Auth dismissed')
        };
        
        console.log('✅ Minimal Freedom Mock Ready');
        """
    }
    
    // Get version info
    func getVersionInfo() -> [String: Any] {
        return [
            "version": "1.0.0",
            "platform": platformName,
            "injectionTime": "atDocumentStart",
            "features": [
                "tokenGeneration",
                "configurationUpdates",
                "nativeLogging",
                "eventDispatching"
            ]
        ]
    }
}