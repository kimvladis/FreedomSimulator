import Foundation
import Contacts

/// Backs `window.FreedomApp.searchContacts(text)` with the device address book.
///
/// Contract (ai-front `FreedomAppService.searchContacts`): the web app calls `searchContacts(text)`
/// and waits for `window.FreedomWebApp.onContactsResult([{ id, name, phone }, ...])`. Pending calls
/// are matched FIFO, so every call must be answered exactly once — with `[]` on denial or error.
///
/// A contact matches when every whitespace-separated term of the query occurs in its name, nickname
/// or organization (case- and diacritic-insensitive), or when the query's digits occur in one of its
/// phone numbers. Each phone number becomes its own entry.
final class ContactsSearchService {

    struct Contact: Encodable {
        let id: String
        let name: String
        let phone: String
    }

    typealias Logger = (String, FreedomLogType) -> Void

    // An empty query matches everyone — cap the payload instead of dumping the whole address book.
    private let maxResults = 50
    // Fewer digits than this match too many numbers to be a meaningful phone search.
    private let minPhoneDigits = 3

    private let store = CNContactStore()
    private let queue = DispatchQueue(label: "FreedomSimulator.contacts", qos: .userInitiated)

    /// Completion is always called on the main queue.
    func search(text: String, logger: Logger? = nil, completion: @escaping ([Contact]) -> Void) {
        let finish: ([Contact]) -> Void = { result in DispatchQueue.main.async { completion(result) } }

        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined:
            store.requestAccess(for: .contacts) { [weak self] granted, error in
                guard let self = self, granted else {
                    logger?("📇 Contacts access denied\(error.map { ": \($0.localizedDescription)" } ?? "")", .warning)
                    finish([])
                    return
                }
                self.queue.async { finish(self.fetch(text: text, logger: logger)) }
            }
        case .denied, .restricted:
            logger?("📇 Contacts access denied — allow it in Settings › Privacy › Contacts", .warning)
            finish([])
        default: // .authorized, and .limited on iOS 18+
            queue.async { finish(self.fetch(text: text, logger: logger)) }
        }
    }

    // Runs on `queue`: enumerateContacts is synchronous and must stay off the main thread.
    private func fetch(text: String, logger: Logger?) -> [Contact] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let queryDigits = Self.digits(query)
        let searchByPhone = queryDigits.count >= minPhoneDigits
        let maxResults = self.maxResults

        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.sortOrder = .userDefault

        var results: [Contact] = []
        do {
            try store.enumerateContacts(with: request) { contact, stop in
                let phones = contact.phoneNumbers.map { $0.value.stringValue }
                guard !phones.isEmpty else { return }

                let name = Self.displayName(for: contact) ?? phones[0]
                let haystack = [name, contact.nickname, contact.organizationName].joined(separator: " ")
                let nameMatches = terms.allSatisfy {
                    haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }

                for (index, phone) in phones.enumerated() {
                    guard nameMatches || (searchByPhone && Self.phoneMatches(phone, queryDigits: queryDigits)) else { continue }
                    let id = index == 0 ? contact.identifier : "\(contact.identifier)-\(index)"
                    results.append(Contact(id: id, name: name, phone: phone))
                    if results.count >= maxResults {
                        stop.pointee = true
                        return
                    }
                }
            }
        } catch {
            logger?("📇 Contacts fetch failed: \(error.localizedDescription)", .error)
            return []
        }

        logger?("📇 searchContacts(\"\(query)\") → \(results.count) result(s)", .info)
        return results
    }

    private static func displayName(for contact: CNContact) -> String? {
        let candidates = [
            CNContactFormatter.string(from: contact, style: .fullName),
            contact.organizationName,
            contact.nickname,
        ]
        return candidates.compactMap { $0 }.first { !$0.isEmpty }
    }

    /// "8 701 …" and "+7 701 …" are the same number: a leading 8 is the domestic trunk prefix and is
    /// normalized to country code 7 on both sides. In the query an 8 is only a trunk prefix at the very
    /// start, so the normalized query must match from the start; the raw query may match anywhere.
    static func phoneMatches(_ phone: String, queryDigits: String) -> Bool {
        let phoneDigits = normalizedPhoneDigits(phone)
        if phoneDigits.contains(queryDigits) { return true }
        guard queryDigits.hasPrefix("8") else { return false }
        return phoneDigits.hasPrefix("7" + queryDigits.dropFirst())
    }

    private static func normalizedPhoneDigits(_ phone: String) -> String {
        let d = digits(phone)
        return d.count == 11 && d.hasPrefix("8") ? "7" + d.dropFirst() : d
    }

    private static func digits(_ s: String) -> String {
        s.filter { $0.isASCII && $0.isNumber }
    }
}
