import Foundation

/// A ticket link the user pasted into Add (DESIGN §3.1). Before it leaves the phone it is reduced
/// to scheme, host and path: query strings and fragments carry tracking ids, emails and order
/// numbers, and the server only needs the event page (ARCHITECTURE §4.1, `/resolve-url`).
public enum PastedLink {
    public static let maxLength = 1_000

    /// https URL with no query, fragment, user or password; nil if it isn't a web link.
    public static func sanitize(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, host.contains(".") else { return nil }
        parts.scheme = "https"
        parts.host = host.lowercased()
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        parts.port = nil
        guard let clean = parts.url, clean.absoluteString.count <= maxLength else { return nil }
        return clean
    }

    /// The first web link in pasted text ("Your tickets: https://... Enjoy the show").
    public static func firstLink(in text: String) -> URL? {
        let types: NSTextCheckingResult.CheckingType = .link
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url, let clean = sanitize(url) { return clean }
        }
        return nil
    }
}
