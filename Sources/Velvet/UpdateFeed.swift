import CryptoKit
import Foundation

/// Only a verified release can supply a version, file size or digest.
struct UpdateFeed: Sendable {
    let version: String
    let build: Int
    let bytes: Int
    private let sha256: String

    private static let releases = URL(string: "https://github.com/Flexxkii/Velvet/releases/")!
    private static let manifestLimit = 8 * 1024
    private static let installerLimit = 64 * 1024 * 1024

    var filename: String { "Velvet-\(version)-arm64-unnotarized.dmg" }
    var downloadURL: URL { Self.releases.appending(path: "download/v\(version)/\(filename)") }

    private struct Payload: Decodable {
        let version: String
        let build: Int
        let bytes: Int
        let sha256: String
    }

    init(manifest: Data, publicKey: Data) throws {
        let decoder = JSONDecoder()
        guard manifest.count <= Self.manifestLimit,
              let envelope = try? decoder.decode([String: String].self, from: manifest),
              envelope.count == 2,
              let payload = envelope["payload"].flatMap({ Data(base64Encoded: $0) }),
              let signature = envelope["signature"].flatMap({ Data(base64Encoded: $0) }),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: payload) else { throw Failure.manifest }

        // Check the signed bytes before decoding. Codable alone ignores unknown fields.
        guard let fields = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              fields.count == 4,
              let value = try? decoder.decode(Payload.self, from: payload),
              Self.components(value.version) != nil, value.build > 0,
              (1...Self.installerLimit).contains(value.bytes),
              value.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw Failure.manifest }
        version = value.version
        build = value.build
        bytes = value.bytes
        sha256 = value.sha256
    }

    static func buildNumber(_ text: String?) -> Int? {
        guard let text, let number = Int(text), number > 0, String(number) == text else { return nil }
        return number
    }

    static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var result: [Int] = []
        for part in parts {
            guard let number = Int(part), number >= 0, String(number) == part else { return nil }
            result.append(number)
        }
        return result
    }

    func isNewer(than version: String, build: Int) -> Bool {
        guard build > 0, self.build > build,
              let installed = Self.components(version),
              let available = Self.components(self.version) else { return false }
        return installed.lexicographicallyPrecedes(available)
    }

    @concurrent static func latest() async throws -> UpdateFeed {
        guard let key = Bundle.main.infoDictionary?["VelvetUpdatePublicKey"] as? String,
              let raw = Data(base64Encoded: key) else { throw Failure.manifest }
        let url = releases.appending(path: "latest/download/velvet-update.json")
        let data = try await fetch(url, limit: manifestLimit, timeout: 20)
        return try UpdateFeed(manifest: data, publicKey: raw)
    }

    @concurrent func download() async throws -> Data {
        let data = try await Self.fetch(downloadURL, limit: bytes, timeout: 180)
        try verify(data)
        try Task.checkCancellation()
        return data
    }

    func verify(_ data: Data) throws {
        guard data.count == bytes,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256
        else { throw Failure.installer }
    }

    private static func fetch(_ url: URL, limit: Int, timeout: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (stream, response) = try await session.bytes(from: url, delegate: ReleaseRedirects())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let finalURL = http.url, ReleaseRedirects.allows(finalURL) else { throw Failure.network }
            guard response.expectedContentLength <= limit else { throw Failure.oversized }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in stream {
                guard data.count < limit else { throw Failure.oversized }
                if data.count.isMultiple(of: 16384) { try Task.checkCancellation() }
                data.append(byte)
            }
            try Task.checkCancellation()
            return data
        } catch {
            try Task.checkCancellation()
            throw error as? Failure ?? Failure.network
        }
    }

    enum Failure: LocalizedError {
        case manifest, installer, oversized, network

        var errorDescription: String? {
            switch self {
            case .manifest: "Velvet couldn’t verify the update information. Try again later."
            case .installer: "The installer doesn’t match the signed release. Download it again."
            case .oversized: "The update download exceeded its size limit and was stopped."
            case .network: "Velvet couldn’t retrieve the update from GitHub. Check your connection and try again."
            }
        }
    }
}

/// GitHub resolves the latest release, then redirects to its asset server.
final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
    static func allows(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil &&
        (url.port == nil || url.port == 443) &&
        (url.host == "github.com" || url.host == "release-assets.githubusercontent.com")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, Self.allows(url) else { return nil }
        return request
    }
}
