// Freedom host bridge: window.FreedomApp / window.FreedomWebApp as the superapp exposes them.
//
// One file for both simulators: the iOS app bundles it as a resource (FreedomBridge.swift,
// getFreedomMockScript) and the Android app as an asset (FreedomBridge.kt). Every message to
// native goes through __post(), which picks the platform's channel:
//   - iOS:     window.webkit.messageHandlers.<channel>.postMessage(object)
//   - Android: window.<channel>.postMessage(string)  (WebMessageListener / JavascriptInterface)
// Channels: freedomNative (actions) and freedomLog (logging).
//
// Native prepends `window.__FREEDOM_NATIVE_CONFIG__ = { apiEndpoint, platform };` and injects the
// result at document start, before any page script runs. The account's password never reaches
// the page. Keep it ES5 with no build step: it runs as-is in WKWebView and Android WebView.
(function (mockConfig) {
    console.log('🚀 Freedom Mock Script Loading...');

    function __post(channel, payload) {
        var handlers = window.webkit && window.webkit.messageHandlers;
        if (handlers && handlers[channel]) {
            handlers[channel].postMessage(payload);
            return;
        }
        var android = window[channel];
        if (android && typeof android.postMessage === 'function') {
            android.postMessage(JSON.stringify(payload));
            return;
        }
        throw new Error('Freedom bridge channel "' + channel + '" is not available');
    }

    // Native logging bridge
    function nativeLog(message, level) {
        try {
            __post('freedomLog', { message: String(message), level: level || 'info', timestamp: Date.now() });
        } catch (e) {
            console.log('[Freedom Mock] ' + message);
        }
    }

    // Promise resolution glue for the native token fetch
    var nativeFetch = {
        nextId: 1,
        pending: {},
        resolve: function (id, token) {
            var p = this.pending[id];
            if (p) { delete this.pending[id]; p.resolve(token); }
        },
        reject: function (id, message) {
            var p = this.pending[id];
            if (p) { delete this.pending[id]; p.reject(new Error(message || 'Native fetch failed')); }
        }
    };
    window.__FREEDOM_NATIVE_FETCH_INTERNAL__ = nativeFetch;

    var freedomAppImpl = {
        authorize: function () {
            nativeLog('FreedomApp.authorize() called', 'info');

            // Native signs the account in at hermes /api/auth/login (no CORS) and resolves
            // this Promise with the token.
            var id = 'req_' + nativeFetch.nextId++;
            nativeLog('Requesting native token fetch (id=' + id + ')', 'info');
            return new Promise(function (resolve, reject) {
                nativeFetch.pending[id] = { resolve: resolve, reject: reject };
                try {
                    __post('freedomNative', {
                        action: 'fetchToken',
                        id: id,
                        endpoint: mockConfig.apiEndpoint || '',
                        headers: { 'Accept': 'application/json' }
                    });
                } catch (e) {
                    delete nativeFetch.pending[id];
                    reject(e);
                }
            }).then(function (token) {
                try {
                    if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthSuccess === 'function') {
                        window.FreedomWebApp.onAuthSuccess(token);
                    }
                } catch (e) { nativeLog('Error calling onAuthSuccess: ' + e.message, 'warning'); }
                return token;
            }).catch(function (err) {
                try {
                    if (window.FreedomWebApp && typeof window.FreedomWebApp.onAuthError === 'function') {
                        window.FreedomWebApp.onAuthError();
                    }
                } catch (e) { nativeLog('Error calling onAuthError: ' + e.message, 'warning'); }
                nativeLog('Native token fetch failed: ' + err.message, 'error');
                throw err;
            });
        },

        backToApp: function () {
            nativeLog('FreedomApp.backToApp() called', 'info');
            try {
                __post('freedomNative', { action: 'backToApp', timestamp: Date.now() });
            } catch (e) {
                // no-op outside the simulator
            }
        },

        closeSplashScreen: function () {
            nativeLog('FreedomApp.closeSplashScreen() called', 'info');
            try {
                __post('freedomNative', { action: 'closeSplashScreen', timestamp: Date.now() });
            } catch (e) {
                nativeLog('closeSplashScreen bridge not available: ' + e.message, 'warning');
            }
        },

        dynamicApi: function (method, url, headers, postData) {
            nativeLog('FreedomApp.dynamicApi() called: ' + method + ' ' + url, 'info');
            try {
                __post('freedomNative', {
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

        searchContacts: function (text) {
            nativeLog('FreedomApp.searchContacts() called', 'info');
            // No try/catch: if the bridge is missing, the throw lets the web app drop its
            // pending request instead of waiting for an onContactsResult that never comes.
            __post('freedomNative', {
                action: 'searchContacts',
                text: text == null ? '' : String(text),
                timestamp: Date.now()
            });
        }
    };

    // navigate / openInBrowser: the superapp opens a link (a partner's payment page) in its
    // in-app browser. Only the iOS simulator implements it (SFSafariViewController): without
    // these the page falls back to window.open, which WKWebView drops. Android keeps that
    // fallback, so the methods appear only where the iOS channel exists.
    var iosHandlers = window.webkit && window.webkit.messageHandlers;
    if (iosHandlers && iosHandlers.freedomNative) {
        var openUrl = function (name) {
            return function (url) {
                nativeLog('FreedomApp.' + name + '() called: ' + url, 'info');
                try {
                    __post('freedomNative', { action: 'openUrl', url: String(url), timestamp: Date.now() });
                } catch (e) {
                    nativeLog('openUrl bridge not available: ' + e.message, 'warning');
                }
            };
        };
        freedomAppImpl.navigate = openUrl('navigate');
        freedomAppImpl.openInBrowser = openUrl('openInBrowser');
    }

    // Merge with an existing FreedomApp, and keep our APIs if page code overwrites it later.
    window.FreedomApp = Object.assign(window.FreedomApp || {}, freedomAppImpl);
    function ensureFreedomAppAPIs() {
        if (!window.FreedomApp) window.FreedomApp = {};
        Object.keys(freedomAppImpl).forEach(function (k) {
            if (typeof window.FreedomApp[k] !== 'function') {
                window.FreedomApp[k] = freedomAppImpl[k];
            }
        });
    }
    ensureFreedomAppAPIs();
    var reattach = setInterval(ensureFreedomAppAPIs, 5000);
    window.addEventListener('beforeunload', function () { try { clearInterval(reattach); } catch (_) {} });

    // Callbacks the superapp calls on the page
    window.FreedomWebApp = {
        onAuthSuccess: function (token) {
            nativeLog('FreedomWebApp.onAuthSuccess called with: ' + (token ? String(token).substring(0, 50) + '...' : 'null'), 'success');
            try {
                window.dispatchEvent(new CustomEvent('freedomnative#authsuccess', { detail: token }));
                nativeLog('Dispatched freedomnative#authsuccess event', 'info');
            } catch (e) {
                nativeLog('Failed to dispatch custom event: ' + e.message, 'warning');
            }
        },

        onAuthError: function () {
            nativeLog('FreedomWebApp.onAuthError called', 'error');
        },

        onAuthDismissed: function () {
            nativeLog('FreedomWebApp.onAuthDismissed called', 'warning');
        },

        dynamicApiResult: function (result) {
            try { nativeLog('FreedomWebApp.dynamicApiResult called (' + (typeof result) + ')', 'info'); } catch (e) {}
        },

        onContactsResult: function (contacts) {
            try {
                nativeLog('FreedomWebApp.onContactsResult called (' +
                    (Array.isArray(contacts) ? contacts.length + ' contacts' : typeof contacts) + ')', 'info');
            } catch (e) {}
        }
    };

    window.__FREEDOM_MOCK_SIMULATOR__ = true;
    window.__FREEDOM_MOCK_CONFIG__ = mockConfig;

    nativeLog('✅ Freedom Mock initialized successfully!', 'success');
    nativeLog('Available: window.FreedomApp, window.FreedomWebApp', 'info');
    nativeLog('Config: ' + JSON.stringify(mockConfig), 'info');

    document.addEventListener('DOMContentLoaded', function () {
        nativeLog('DOM loaded - Freedom mock ready for use', 'success');
        if (typeof window.FreedomApp !== 'undefined') {
            nativeLog('✓ window.FreedomApp is accessible', 'success');
        } else {
            nativeLog('✗ window.FreedomApp is not accessible', 'error');
        }
    });
    if (document.readyState === 'complete' || document.readyState === 'interactive') {
        nativeLog('DOM already ready - Freedom mock available', 'success');
    }

    console.log('✅ Freedom Mock Script Loaded Successfully');
})(window.__FREEDOM_NATIVE_CONFIG__ || {});
