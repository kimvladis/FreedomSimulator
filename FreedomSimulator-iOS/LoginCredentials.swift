import Foundation
import Security

/// The hermes account the simulator signs in with (FAIA-1865).
///
/// `FreedomApp.authorize()` goes through the native side: it POSTs `{ login, password }` to
/// hermes's `/api/auth/login` and hands the returned token to the web app's Promise. hermes puts
/// the account's own IIN, phone and name in the token; the simulator never sends an identity.
/// The login lives in UserDefaults, the password in the Keychain.
struct LoginCredentials: Equatable {
    let login: String
    let password: String

    static let empty = LoginCredentials(login: "", password: "")

    var isComplete: Bool {
        !login.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    /// JSON body for POST /api/auth/login.
    var tokenRequestBody: [String: String] {
        ["login": login.trimmingCharacters(in: .whitespaces), "password": password]
    }

    /// UserDefaults key holding the login.
    static let loginKey = "hermesLogin"

    /// The saved login and the Keychain password.
    static var saved: LoginCredentials {
        LoginCredentials(
            login: UserDefaults.standard.string(forKey: loginKey) ?? "",
            password: PasswordStore.read() ?? ""
        )
    }
}

/// The account password, kept in the Keychain of this device only: never in UserDefaults,
/// the injected JavaScript or the console.
enum PasswordStore {
    private static let service = "com.freedom-simulator.hermes-login"
    private static let account = "password"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the stored password; an empty one deletes it.
    static func save(_ password: String) {
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty, let data = password.data(using: .utf8) else { return }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
