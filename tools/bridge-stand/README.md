# Bridge stand

A local page plus a stub hermes login that check the simulator's `window.FreedomApp` end to end,
without VPN and without a real account. Python 3 standard library only.

```bash
python3 tools/bridge-stand/stand.py        # listens on 127.0.0.1:8765
```

Point a simulator at it, launch with any login and password (the stub accepts anything; they go
only to this stand), and the page runs five checks, shows them, and posts them back to the
stand's stdout as a `"report"` JSON line:

| Check | Passes when |
|---|---|
| injected before page scripts | `window.FreedomApp.authorize` exists when the page's first script runs |
| config | `window.__FREEDOM_MOCK_CONFIG__` is set (`apiEndpoint`, `platform`) |
| `authorize()` | the stub's token resolves the Promise and fires `freedomnative#authsuccess` |
| `dynamicApi()` bundled mock | POST `/money-transfer/phone/search` is answered from `Mocks/` |
| `searchContacts()` | `onContactsResult` gets an array (add a contact named "Bridge…" to see one) |

## Android emulator

Inside the emulator the Mac is `10.0.2.2`. Build with the stand's addresses (environment
variables, so `local.properties` stays as it is), install, launch:

```bash
cd FreedomSimulator-Android
FREEDOM_MINIAPP_URL=http://10.0.2.2:8765/ FREEDOM_API_ENDPOINT=http://10.0.2.2:8765/api/auth/login ./gradlew :app:installDebug
```

Build again without them to get back to prod apollo / hermes, and
`adb shell pm clear com.freedomsimulator.android.dev` to drop the stand's login.

## iOS simulator

The simulator shares the Mac's network, so `localhost` works. In Xcode, Product › Scheme ›
Edit Scheme › Run › Arguments › Environment Variables:

```
FREEDOM_MINIAPP_URL   http://localhost:8765/
FREEDOM_API_ENDPOINT  http://localhost:8765/api/auth/login
```

Or for an installed build, `SIMCTL_CHILD_` passes them through `simctl launch`:

```bash
SIMCTL_CHILD_FREEDOM_MINIAPP_URL=http://localhost:8765/ SIMCTL_CHILD_FREEDOM_API_ENDPOINT=http://localhost:8765/api/auth/login xcrun simctl launch booted com.kimvladis.freedom-simulator
```

Launching again without the variables goes back to the build's mini-app and endpoint. The
stand's login stays in the app (UserDefaults and Keychain) until you replace it on the main
screen or delete the app.
