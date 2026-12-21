import Foundation

/// User-facing sections exposed in the signed-in Netflix navigation.
public enum Catalogue: String, CaseIterable, Identifiable, Sendable {
    case home = "/browse"
    case series = "/browse/genre/83"
    case films = "/browse/genre/34399"
    case popular = "/latest"
    case games = "/games"
    case languages = "/browse/original-audio"
    case library = "/browse/my-list"

    public var id: String { rawValue }
    public var url: URL { URL(string: "https://www.netflix.com" + rawValue)! }

    public init?(url: URL?) {
        guard let url, NetflixURL.allows(url), url.host == "www.netflix.com" else { return nil }
        self.init(rawValue: url.path)
    }

    public static func search(_ text: String) -> URL? {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.netflix.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: term)]
        // A literal plus must survive form-style query parsing on the server.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    public static func query(in url: URL?) -> String? {
        guard let url, NetflixURL.allows(url), url.host == "www.netflix.com", url.path == "/search",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        else { return nil }
        var parts = URLComponents()
        parts.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%20")
        return parts.queryItems?.first(where: { $0.name == "q" })?.value
    }
}
