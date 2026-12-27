import Foundation
import Security

/// The calendar's own link, from Home Assistant's "Links and token" page:
/// http://192.168.0.182/eink_calendar/kitchen_calendar?token=…&view=touch
struct CalendarLink: Equatable {
    var base: URL
    var device: String
    var token: String

    enum Problem: LocalizedError, Equatable {
        case notALink, noToken, wrongPage

        var errorDescription: String? {
            switch self {
            case .notALink: "That doesn’t look like a web address. It should start with http://"
            case .noToken: "The end of the link is missing. Copy all of it, including the part after “token=”."
            case .wrongPage: "That’s not the calendar’s link. In Home Assistant, copy the one under “iPad or Raspberry Pi”."
            }
        }
    }

    init(_ text: String) throws {
        // Copying from the settings page can bring quotes or a line break along.
        var clean = text.components(separatedBy: .whitespacesAndNewlines).joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "`'\"“”<>"))
        if !clean.contains("://"), clean.contains("/eink_calendar/") { clean = "http://" + clean }
        guard let parts = URLComponents(string: clean), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty else { throw Problem.notALink }
        let path = parts.path.split(separator: "/").map(String.init)
        guard let i = path.firstIndex(of: "eink_calendar"), i + 1 < path.count else { throw Problem.wrongPage }
        guard let token = parts.queryItems?.first(where: { $0.name == "token" })?.value, !token.isEmpty else {
            throw Problem.noToken
        }
        var root = URLComponents()
        root.scheme = scheme
        root.host = host
        root.port = parts.port
        guard let base = root.url else { throw Problem.notALink }
        (self.base, device, self.token) = (base, path[i + 1], token)
    }

    /// The form it's saved in, which `init` reads back.
    var text: String { "\(base.absoluteString)/eink_calendar/\(device)?token=\(token)" }
}

/// The link holds the token, so it lives in the keychain, not in settings.
enum LinkStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "WallCalendarTV",
         kSecAttrAccount as String: "link"]
    }

    static func load() -> CalendarLink? {
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? CalendarLink(text)
    }

    @discardableResult
    static func save(_ link: CalendarLink) -> Bool {
        remove()
        var item = query
        item[kSecValueData as String] = Data(link.text.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
