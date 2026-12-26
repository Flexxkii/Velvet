import Foundation

public enum NetflixURL {
    public static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
            return false
        }
        return host == "netflix.com" || host.hasSuffix(".netflix.com")
    }

    /// Rebuild shared links without tracking parameters or navigation actions.
    public static func sharedLink(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), allows(url),
              ["netflix.com", "www.netflix.com"].contains(url.host?.lowercased()) else { return nil }
        var parts = url.path(percentEncoded: true).dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 3, parts[0].wholeMatch(of: /[a-zA-Z]{2}(-[a-zA-Z]{2})?/) != nil {
            parts.removeFirst()
        }
        let kind: String
        let identifier: String
        if parts.count == 2, ["title", "watch"].contains(parts[0]) {
            kind = String(parts[0])
            identifier = String(parts[1])
        } else if parts == ["browse"], let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "jbv" })?.value {
            kind = "title"
            identifier = value
        } else { return nil }
        guard validIdentifier(identifier[...]) else { return nil }
        return URL(string: "https://www.netflix.com/\(kind)/\(identifier)")
    }

    public static func isPlayer(_ url: URL?) -> Bool {
        guard let url, allows(url), url.host == "www.netflix.com" else { return false }
        return isWatchPath(url.path(percentEncoded: true))
    }

    package static func isWatchPath(_ path: String) -> Bool {
        let prefix = "/watch/"
        return path.hasPrefix(prefix) && validIdentifier(path.dropFirst(prefix.count))
    }

    private static func validIdentifier(_ identifier: Substring) -> Bool {
        identifier.wholeMatch(of: /[0-9]{1,16}/) != nil
    }
}
