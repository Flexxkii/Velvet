import Foundation
import ImageIO
import SwiftUI

/// Never forward cookies, credentials, or redirects to a poster server.
final class PosterRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

enum ArtworkLoader {
    private static let limit = 2 * 1024 * 1024
    private static let session = makeSession()

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: PosterRequest(), delegateQueue: nil)
    }

    @concurrent static func load(_ url: URL, maxPixelSize: Int = 512) async -> CGImage? {
        guard !Task.isCancelled, RecentTitle.imageURL(url.absoluteString) == url else { return nil }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            // End rejected or abandoned transfers without invalidating the shared session.
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, http.mimeType?.hasPrefix("image/") == true,
                  http.expectedContentLength <= limit else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit, !Task.isCancelled else { return nil }
                data.append(byte)
            }
            guard !Task.isCancelled else { return nil }
            return thumbnail(data, maxPixelSize: maxPixelSize)
        } catch { return nil }
    }

    static func thumbnail(_ data: Data, maxPixelSize: Int = 512) -> CGImage? {
        guard data.count <= limit, let image = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }
}

/// Keep artwork in the view that requested it. Reused rows must never
/// display the previous title's image while a new request is pending.
struct PosterImage<Placeholder: View>: View {
    let url: URL?
    var maxPixelSize = 512
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var poster: (url: URL, image: CGImage)?

    var body: some View {
        if let poster, poster.url == url {
            Image(decorative: poster.image, scale: 1).resizable().scaledToFill()
        } else {
            placeholder().task(id: url) {
                poster = nil
                guard let url, let image = await ArtworkLoader.load(url, maxPixelSize: maxPixelSize),
                      !Task.isCancelled else { return }
                poster = (url, image)
            }
        }
    }
}
