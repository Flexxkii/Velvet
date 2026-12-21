import Foundation

public enum NetflixURL {
    public static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
            return false
        }
        return host == "netflix.com" || host.hasSuffix(".netflix.com")
    }

    public static func isPlayer(_ url: URL?) -> Bool {
        guard let url, allows(url), url.host == "www.netflix.com" else { return false }
        let parts = url.pathComponents
        return parts.count == 3 && parts[1] == "watch" && UInt64(parts[2]) != nil
    }
}
