# Freedom WebView Simulator

A macOS native application that simulates the Freedom superapp environment for testing web applications that require `window.FreedomApp.authorize()` functionality.

> An Android version lives in [`FreedomSimulator-Android/`](FreedomSimulator-Android/README.md) (Kotlin, Jetpack Compose). Both apps inject the same bridge script, [`Shared/bridge/freedom-bridge.js`](Shared/bridge/freedom-bridge.js), and serve the same QA fixtures from `FreedomSimulator-iOS/Mocks/`. To check either app's bridge without VPN or a real account, use the local [bridge stand](tools/bridge-stand/README.md).

## Overview

This simulator solves the problem of testing Freedom WebView integrations without access to the actual superapp. It provides a native macOS app with WKWebView that:

- ✅ Injects `window.FreedomApp` and `window.FreedomWebApp` at document start
- ✅ Configurable token generation (JWT, Simple, UUID formats)
- ✅ Simulates network delays and failure scenarios
- ✅ Real-time console logging with native bridge
- ✅ Developer-friendly UI controls for testing different scenarios
- ✅ Signs a hermes account in by login and password (`POST /api/auth/login`, FAIA-1865) and hands the token to `authorize()`
- ✅ Optional native-side token fetch fallback (bypasses CORS) via message handler

## Key Features

### JavaScript API Simulation
The simulator provides these global objects in your web application:

```javascript
// Authorize and get token
window.FreedomApp.authorize() // Returns token or Promise<token>

// Callbacks for handling auth results
window.FreedomWebApp.onAuthSuccess(token)
window.FreedomWebApp.onAuthError()
window.FreedomWebApp.onAuthDismissed()
```

### Configurable Testing Scenarios
- **Token Delay**: 0-5000ms (simulates network latency)
- **Failure Rate**: 0-100% (simulates auth failures)
- **Token Formats**: JWT, Simple, UUID

### Token Generation
- **JWT**: Full JSON Web Token with header, payload, signature
- **Simple**: `freedom_sim_[timestamp]_[random]`
- **UUID**: Standard UUID v4 format

### Sign-in: hermes login and password
`window.FreedomApp.authorize()` asks the native side for a token: it POSTs `{ login, password }` of the account entered on the main screen (Account) to hermes's `POST /api/auth/login` with `URLSession` (no CORS) and resolves the Promise with the token, calling `window.FreedomWebApp.onAuthSuccess(token)`; on failure it rejects, calls `onAuthError()` and logs hermes's own message (wrong login or password, too many attempts).

hermes puts the account's own IIN, phone and name in the token: the simulator never sends an identity, and there is no shared API key any more (generate-token has no route outside the cluster since FAIA-1864). Accounts are hermes's `LOGIN_ACCOUNTS` (Vault); ask a platform administrator for one. The login is kept in UserDefaults, the password in the Keychain (this device only); neither reaches the page or the console.

Defaults: the mini-app is prod apollo, `https://apollo.int.freedomgpt.kz/`, and the login endpoint `https://hermes.int.freedomgpt.kz/api/auth/login`; both are on the VPN. Point `FREEDOM_API_ENDPOINT` (xcconfig or scheme env) at another hermes's `/api/auth/login` for test or stage.

## Requirements

- macOS 10.15+ (Catalina or newer)
- Xcode 14.0+ for building from source

## Building and Running

### Option 1: Build in Xcode (Recommended)
1. Open `FreedomSimulator.xcodeproj` in Xcode
2. Select the FreedomSimulator scheme
3. Press Cmd+R to build and run

### Option 2: Command Line Build
```bash
cd FreedomSimulator
xcodebuild -project FreedomSimulator.xcodeproj -scheme FreedomSimulator -configuration Debug build
open build/Debug/FreedomSimulator.app
```

### Configure the login endpoint
`FREEDOM_API_ENDPOINT` (in `Development.xcconfig` / `Production.xcconfig`, or the Xcode scheme's environment) is hermes's login, e.g. `https://hermes-test.int.freedomgpt.kz/api/auth/login`; unset uses prod's `https://hermes.int.freedomgpt.kz/api/auth/login`. The account itself is entered on the main screen; Launch stays disabled until login and password are filled in.

## Usage

1. **Launch the simulator**
   - Run the app from Xcode or the built .app bundle

2. **Configure your test scenario**
   - Set token delay (0-5000ms)
   - Adjust failure rate (0-100%)
   - Choose token format (JWT, Simple, UUID)

3. **Load your web application**
   - Enter your app's URL (e.g., `http://localhost:5173`)
   - Click "Load" to navigate to your app

4. **Test authentication**
   - Your web app can now call `window.FreedomApp.authorize()`
   - Use the "🔐 Test Auth" button to test programmatically
   - Use the "❌ Test Failure" button to trigger error callbacks

5. **Backend token mode**
   - `authorize()` signs the main screen's account in at hermes (`FREEDOM_API_ENDPOINT`) and returns/dispatches the token.
   - Adjust delay and failure rate to simulate network conditions and errors.
   - If your backend blocks CORS for the page origin, set `FREEDOM_USE_NATIVE_FETCH=1` to let the app fetch the token natively and return it to JS (bypassing CORS entirely).

5. **Monitor the console**
   - Real-time logging shows all interactions
   - Clear button to reset console output

## Integration Example

In your web application, integrate with Freedom like this:

```javascript
// Check if FreedomApp is available
if (typeof window.FreedomApp !== 'undefined') {
  try {
    const token = await window.FreedomApp.authorize();
    console.log('Got token:', token);
    
    // Notify superapp of success
    if (window.FreedomWebApp?.onAuthSuccess) {
      window.FreedomWebApp.onAuthSuccess(token);
    }
  } catch (error) {
    console.error('Auth failed:', error);
    
    // Notify superapp of error
    if (window.FreedomWebApp?.onAuthError) {
      window.FreedomWebApp.onAuthError();
    }
  }
} else {
  console.warn('FreedomApp not available - running outside superapp');
}
```

## Architecture

### Core Components

1. **AppDelegate.swift**: App lifecycle management
2. **ViewController.swift**: Main UI controller with WKWebView
3. **FreedomBridge.swift**: JavaScript injection and bridge logic
4. **Main.storyboard**: UI layout and outlet connections
5. **Info.plist**: App configuration and permissions

### JavaScript Injection Strategy

The simulator uses `WKUserScript` with `.atDocumentStart` injection timing, which ensures:
- Scripts are injected before any page JavaScript runs
- `window.FreedomApp` is available immediately
- Perfect simulation of real superapp behavior
- No timing issues or race conditions

### Bridge Communication

Native-to-Web communication via:
- JavaScript evaluation for triggering auth
- `WKScriptMessageHandler` for logging from web to native
- `WKScriptMessageHandler` channel `freedomNative` for native token fetch (CORS bypass)
- Real-time configuration updates during testing
- Environment-variable-driven configuration for backend token integration

## Technical Details

### Token Generation Logic

**JWT Tokens** include:
```json
{
  "header": {"alg": "HS256", "typ": "JWT"},
  "payload": {
    "sub": "simulator-user-[timestamp]",
    "iat": 1234567890,
    "exp": 1234571490,
    "freedom_simulator": true,
    "platform": "macOS"
  },
  "signature": "simulator-sig-[random]"
}
```

**Event Dispatching**
The simulator dispatches custom events for framework integration:
```javascript
// Listen for auth success events
window.addEventListener('freedomnative#authsuccess', (event) => {
  console.log('Token received:', event.detail);
});
```

## Troubleshooting

### Common Issues

**WebView doesn't load**
- Check your URL format (include `http://` or `https://`)
- Verify your local server is running
- Check firewall settings for localhost access

**FreedomApp not found**
- Verify the console shows "✅ FreedomApp is available in page"
- Check if JavaScript errors are preventing script execution
- Try refreshing the page after app launch

**Token generation fails**
- Check the console for error messages
- Verify token format configuration
- Try reducing failure rate to 0% for testing
- Sign-in failing: check the VPN (hermes.int and apollo.int are internal), the account's login and password, and that `FREEDOM_API_ENDPOINT` points at `/api/auth/login`
- CORS: If your backend does not include the proper CORS headers for the web origin you are testing, browser `fetch()` may fail. As a workaround, enable native-side fetch (bypassing CORS) by setting `FREEDOM_USE_NATIVE_FETCH=1`.

### Debug Mode

Enable enhanced logging by:
1. Opening Safari Developer Tools (Debug menu → Show Web Inspector)
2. Checking browser console for detailed logs
3. Using the native console panel for bridge communication

## Development

### Project Structure
```
FreedomSimulator/
├── FreedomSimulator.xcodeproj        # Xcode project file
├── FreedomSimulator/                 # Source code
│   ├── AppDelegate.swift            # App lifecycle
│   ├── ViewController.swift         # Main UI controller  
│   ├── FreedomBridge.swift          # JS injection logic
│   ├── Info.plist                   # App configuration
│   └── Base.lproj/
│       └── Main.storyboard          # UI layout
└── README.md                        # This file
```

### Contributing

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## License

This project is licensed under the MIT License - see the LICENSE file for details.

---

**Note**: This is a testing/simulation tool only. For production use, integrate with the actual Freedom superapp environment.