# Freedom Simulator: Android

The Android twin of `FreedomSimulator-iOS`: the Freedom mini-app in a fullscreen WebView with
`window.FreedomApp` / `window.FreedomWebApp` injected before any page script runs, and the
native side of every bridge action. Kotlin, Jetpack Compose, `androidx.webkit`.

## What it does

| Bridge call | Native side |
|---|---|
| `FreedomApp.authorize()` | POSTs `{ login, password }` of the main screen's account to hermes `/api/auth/login` (OkHttp, so no CORS) and resolves the Promise with the token |
| `FreedomApp.dynamicApi(method, url, headers, postData)` | Bundled QA fixtures, then the inline fallback mocks, then the network; answers `FreedomWebApp.dynamicApiResult(text)` |
| `FreedomApp.searchContacts(text)` | Address book (asks for `READ_CONTACTS` on first use); answers `FreedomWebApp.onContactsResult([...])`, in call order |
| `FreedomApp.closeSplashScreen()` | Hides the splash; no close button |
| `FreedomApp.backToApp()` | Closes the WebView |
| `<input type="file">` | "Take photo" or "Choose files" when images are accepted and a camera is available, straight to the camera with `capture`, several files with `multiple` |

The main screen has the hermes account, theme and language (passed as `?theme=&language=`),
the console, "Clear auth cache" and the reference configuration, like the iOS app.

## Open and run

In Android Studio: open the `FreedomSimulator-Android` folder and run the `app` configuration on
an emulator or a device.

From the terminal you need JDK 17 and the Android SDK (platform 35, build-tools 35.0.0);
`local.properties` points Gradle at the SDK (`sdk.dir=…`, Android Studio writes it for you).
The wrapper downloads Gradle 8.11.1 and checks its SHA-256:

```bash
export JAVA_HOME=$(/usr/libexec/java_home -v 17)
./gradlew :app:testDebugUnitTest :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

The debug build installs as `com.freedomsimulator.android.dev` ("Freedom (Dev)"); release as
`com.freedomsimulator.android` ("Freedom Simulator").

### Release signing

Releases are signed with the team's key so a new APK installs over the previous one
(`CN=Freedom Simulator, OU=QA`, certificate SHA-256
`DF:A0:51:2B:48:6F:B5:8B:96:6C:EE:E6:17:C4:35:B9:D0:5D:DE:80:98:E3:7F:86:32:FA:07:92:04:37:52:4C`).
It never goes in the repo:

- the keystore: `~/.android/keystores/freedom-simulator-release.p12` (or `RELEASE_STORE_FILE`),
  alias `freedom-simulator` (or `RELEASE_KEY_ALIAS`);
- its password: the macOS login keychain item `freedom-simulator-release-key`, or
  `RELEASE_STORE_PASSWORD` in `local.properties` / the environment (CI).

To build releases on another Mac, copy the keystore there and add the password:

```bash
security add-generic-password -a "$USER" -s freedom-simulator-release-key -w
```

Without the key, `assembleRelease` still works but signs with the debug key and says so; such an
APK won't install over one signed with the team's key (uninstall first). Keep the keystore and its
password backed up in the team's password manager: a lost key means every tester reinstalls.

```bash
./gradlew :app:assembleRelease   # app/build/outputs/apk/release/app-release.apk
```

## Configuration

`local.properties` (gitignored, like `Development.xcconfig` on iOS) next to `settings.gradle.kts`;
an environment variable of the same name works too:

```properties
# hermes login for test or stage; default: prod https://hermes.int.freedomgpt.kz/api/auth/login
FREEDOM_API_ENDPOINT=https://hermes-test.int.freedomgpt.kz/api/auth/login
# the mini-app; default: prod https://apollo.int.freedomgpt.kz/
FREEDOM_MINIAPP_URL=http://10.0.2.2:5173/
```

The login is kept in SharedPreferences, the password encrypted with an AES key in the Android
Keystore. Neither reaches the page or the console.

## Things that differ from iOS

- **localhost**: inside the emulator `localhost` is the emulator. The Mac is `10.0.2.2`, or run
  `adb reverse tcp:5173 tcp:5173` and keep `localhost`. Self-signed HTTPS is trusted for
  `localhost`, `127.0.0.1` and `10.0.2.2` only.
- **VPN**: apollo.int and hermes.int are VPN-only. The emulator goes through the Mac's network;
  a phone needs its own VPN.
- **Bridge transport**: iOS posts objects to `webkit.messageHandlers.<channel>`; here
  `WebViewCompat.addWebMessageListener` creates `window.freedomNative` / `window.freedomLog` whose
  `postMessage` takes a string. The one script both apps inject, `Shared/bridge/freedom-bridge.js`,
  handles both through `__post()`. Channels and the document-start script are limited to the
  mini-app URL's origin.
- **Old WebViews**: without `DOCUMENT_START_SCRIPT` the script is injected on page start (can
  race page scripts); without `WEB_MESSAGE_LISTENER` the channels fall back to
  `addJavascriptInterface` for any origin. Both are logged; update Android System WebView.
- **Back**: the system Back goes back in the WebView's history, then closes it.
- **Console**: the page's own `console.*` also lands in the simulator console, and every line
  goes to logcat (tag `FreedomSimulator`).
- **Debugging the page**: `chrome://inspect` in desktop Chrome (Safari's Web Inspector on iOS).
- **Contacts**: the name, nickname and organization are searched, as on iOS; a number that
  several accounts sync (Google, WhatsApp) is listed once.

## Layout

```
../Shared/bridge/freedom-bridge.js  the injected script, shared with iOS
app/src/main/
  java/com/freedomsimulator/android/
    MainActivity.kt, ui/MainScreen.kt      main screen (MainSimulatorView.swift)
    web/WebViewActivity.kt, WebViewScreen.kt   fullscreen WebView (FullscreenWebViewController.swift)
    web/FileChooser.kt                     <input type="file">: picker and camera
    bridge/FreedomBridge.kt                message dispatch (FreedomBridge.swift)
    bridge/AuthClient.kt                   hermes login
    bridge/DynamicApiClient.kt, MockResponseStore.kt, FallbackMocks.kt
    contacts/ContactsSearch.kt             address book (ContactsSearchService.swift)
    auth/LoginCredentials.kt               account + encrypted password storage
    console/Console.kt                     process-wide log
```

Nothing is copied between the apps: Gradle adds `../Shared/bridge` and
`../FreedomSimulator-iOS/Mocks` as assets directories, and the iOS target bundles
`Shared/bridge/freedom-bridge.js` as a resource. Change the bridge in that one file.

## Checking the bridge

[`tools/bridge-stand`](../tools/bridge-stand/README.md) serves a test page and a stub hermes
login on the Mac; build with its addresses and the page checks injection, `authorize()`,
`dynamicApi()` and `searchContacts()` on the emulator, no VPN or real account needed.

There are no instrumented (on-device) tests yet; JVM unit tests cover mock matching, phone
matching and the file input's accept types.
