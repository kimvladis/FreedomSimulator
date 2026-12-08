import Foundation

/// Serves the bundled QA mock fixtures (`FreedomSimulator-iOS/Mocks/*.json`) for
/// dynamic API calls, so the web mini-app can exercise flows without a live backend.
///
/// **File naming** — `<method>.<path.segments>.json`, where dots map to path
/// separators (hyphens stay literal):
///   `post.money-transfer.phone.search.json` → POST `/money-transfer/phone/search`
///
/// **Content** — one `{ req, res }` object, or an array of them. Each entry may
/// carry an `iteration` (the observed Nth call) and a `req` (`url` / `headers` /
/// `body`). `res` is either a JSON body (object / array) or a status/error string
/// like `"404 Not Found"`. The strings — and `{ "error": … }` descriptors — are QA
/// notes, not usable payloads, so we skip them and only serve real bodies. A request
/// with no serveable mock returns `nil`, letting the caller fall through to the network.
///
/// When several entries could serve a request, we pick the best match by: how many
/// of the entry's `req.body` values appear in the request body, then whether the
/// `iteration` matches the current call count, then the highest (most "settled")
/// iteration. This keeps the simulator working while honouring the sample data.
final class MockResponseStore {

    static let shared = MockResponseStore()

    /// A response returned to the caller.
    struct Match {
        /// The mock path that matched (for logging), e.g. `/card/card/bank`.
        let path: String
        /// The `res` payload serialized as a JSON string.
        let body: String
    }

    private struct Entry {
        let iteration: Int          // 1-based; falls back to file order
        let bodyValues: [String]    // scalar values from req.body, for request matching
        let body: String?           // serialized `res`, or nil when it isn't a usable payload
        let order: Int              // position in file, final tie-breaker
    }

    private struct Definition {
        let method: String          // uppercased, e.g. "POST"
        let path: String            // e.g. "/card/card/bank"
        let entries: [Entry]
    }

    private var definitions: [Definition] = []
    private var callCounts: [String: Int] = [:]   // "METHOD path" -> times served
    private let lock = NSLock()

    private init() { load() }

    // MARK: - Lookup

    /// Returns the best serveable mock for the request, or `nil` to fall through.
    func response(method: String, urlString: String, postData: String?) -> Match? {
        let haystack = urlString.lowercased()
        let wantMethod = method.uppercased()

        // Most specific (longest) path whose method matches and whose path the URL contains.
        let candidate = definitions
            .filter { $0.method == wantMethod && haystack.contains($0.path.lowercased()) }
            .max { $0.path.count < $1.path.count }

        guard let def = candidate else { return nil }

        let serveable = def.entries.filter { $0.body != nil }
        guard !serveable.isEmpty else { return nil }

        let currentCall = bumpCallCount(for: "\(def.method) \(def.path)")
        let body = postData ?? ""

        let best = serveable.max { a, b in
            let sa = score(a, body: body, call: currentCall)
            let sb = score(b, body: body, call: currentCall)
            return sa < sb
        }

        guard let entry = best, let payload = entry.body else { return nil }
        return Match(path: def.path, body: payload)
    }

    /// Ordering key: body-value matches first, then an exact iteration hit, then the
    /// highest iteration, then file order. Encoded as a tuple compared lexicographically.
    private func score(_ entry: Entry, body: String, call: Int) -> (Int, Int, Int, Int) {
        let bodyScore = entry.bodyValues.reduce(0) { $0 + (body.contains($1) ? 1 : 0) }
        let exact = entry.iteration == call ? 1 : 0
        return (bodyScore, exact, entry.iteration, entry.order)
    }

    private func bumpCallCount(for key: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let next = (callCounts[key] ?? 0) + 1
        callCounts[key] = next
        return next
    }

    // MARK: - Loading

    /// HTTP methods that can begin a mock filename; also filters out unrelated bundle JSON.
    private static let methods: Set<String> = ["GET", "POST", "PUT", "DELETE", "PATCH"]

    private func load() {
        // Depending on how the folder is added to the target, the fixtures land either
        // inside a `Mocks/` subdirectory (folder reference) or flat at the bundle root
        // (plain group). Scan both and de-dupe.
        let inSubdir = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "Mocks") ?? []
        let atRoot = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        var seen = Set<String>()
        for url in inSubdir + atRoot {
            let name = url.deletingPathExtension().lastPathComponent
            guard let method = name.split(separator: ".").first.map({ $0.uppercased() }),
                  Self.methods.contains(method),
                  seen.insert(name).inserted else { continue }
            guard let def = parse(url: url) else { continue }
            definitions.append(def)
        }
        print("🎭 MockResponseStore loaded \(definitions.count) endpoint mock(s)")
    }

    private func parse(url: URL) -> Definition? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            print("🎭 MockResponseStore: failed to parse \(url.lastPathComponent)")
            return nil
        }

        // Filename → method + path. e.g. "post.money-transfer.phone.search".
        let name = url.deletingPathExtension().lastPathComponent
        var tokens = name.split(separator: ".").map(String.init)
        guard let method = tokens.first?.uppercased(), tokens.count > 1 else { return nil }
        tokens.removeFirst()
        let path = "/" + tokens.joined(separator: "/")

        let rawEntries: [Any] = (root as? [Any]) ?? [root]
        let entries = rawEntries.enumerated().compactMap { index, raw -> Entry? in
            guard let dict = raw as? [String: Any] else { return nil }
            let iteration = (dict["iteration"] as? Int) ?? (index + 1)
            let req = dict["req"] as? [String: Any]
            let bodyDict = req?["body"] as? [String: Any]
            let bodyValues = bodyDict.map(scalarStrings(in:)) ?? []
            let body = serializedBody(from: dict["res"])
            return Entry(iteration: iteration, bodyValues: bodyValues, body: body, order: index)
        }

        return entries.isEmpty ? nil : Definition(method: method, path: path, entries: entries)
    }

    /// Serializes a `res` value to a JSON string, but only when it is a usable payload:
    /// a JSON array, or an object that isn't an `{ "error": … }` QA descriptor. Status
    /// strings and error descriptors return `nil` so they're never served.
    private func serializedBody(from res: Any?) -> String? {
        let object: Any
        switch res {
        case let array as [Any]:
            object = array
        case let dict as [String: Any]:
            if dict["error"] != nil { return nil }   // documented failure, not a payload
            object = dict
        default:
            return nil                                // status string, comment, or absent
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    /// Flattens the scalar (string/number/bool) values of a `req.body` into strings,
    /// used to disambiguate entries that differ only by request payload.
    private func scalarStrings(in value: Any) -> [String] {
        switch value {
        case let dict as [String: Any]:
            return dict.values.flatMap(scalarStrings(in:))
        case let array as [Any]:
            return array.flatMap(scalarStrings(in:))
        case let string as String:
            return [string]
        case let number as NSNumber:
            // Bools bridge to NSNumber; skip them (too generic to match on).
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return [] }
            return [number.stringValue]
        default:
            return []
        }
    }
}
