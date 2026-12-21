import Foundation
import ImageIO

/// Never forward cookies, credentials, or redirects to a poster server.
private final class PosterRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

enum NowPlayingArtwork {
    private static let limit = 2 * 1024 * 1024

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        return config
    }

    static func load(_ url: URL) async -> CGImage? {
        guard !Task.isCancelled, RecentTitle.imageURL(url.absoluteString) == url else { return nil }
        let session = URLSession(configuration: configuration())
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: url, delegate: PosterRequest())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, http.mimeType?.hasPrefix("image/") == true,
                  http.expectedContentLength <= limit else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit, !Task.isCancelled else { return nil }
                data.append(byte)
            }
            return thumbnail(data)
        } catch { return nil }
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard data.count <= limit, let image = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }
}
