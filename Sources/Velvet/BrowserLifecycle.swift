import Foundation
import Playback

/// A provisional load may fail after WebKit has already restored its old URL.
/// A process exit instead needs the last committed page, including pushState.
struct NavigationRecovery {
    private var current: AnyObject?
    private var request: URL?
    private var provisional: URL?
    private var committed: URL?
    private(set) var retryURL = Catalogue.home.url
    private(set) var networkFailure = false

    mutating func request(_ url: URL) {
        guard NetflixURL.allows(url) else { return }
        request = url
    }

    mutating func start(_ token: AnyObject) {
        current = token
        provisional = request
        request = nil
        networkFailure = false
    }

    mutating func historyChanged(_ url: URL?) {
        guard provisional == nil, let url, NetflixURL.allows(url) else { return }
        committed = url
    }

    mutating func commit(_ token: AnyObject, url: URL?) -> Bool {
        guard token === current else { return false }
        provisional = nil
        historyChanged(url)
        return true
    }

    mutating func finish(_ token: AnyObject, url: URL?) {
        guard commit(token, url: url) else { return }
        current = nil
    }

    mutating func fail(_ token: AnyObject, error: Error) -> Bool {
        guard token === current else { return false }
        defer {
            current = nil
            provisional = nil
        }
        let failure = error as? URLError
        guard failure?.code != .cancelled else { return false }
        let reported = failure?.failingURL.flatMap { NetflixURL.allows($0) ? $0 : nil }
        retryURL = reported ?? provisional ?? committed ?? Catalogue.home.url
        switch failure?.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            networkFailure = true
        default:
            networkFailure = false
        }
        return true
    }

    mutating func terminated() {
        retryURL = committed ?? provisional ?? Catalogue.home.url
        current = nil
        provisional = nil
        request = nil
        networkFailure = false
    }
}

struct FullscreenHandoff {
    let id = UUID()
    let source: URL
    let document: Int
    let destination: URL?
    let deadline: ContinuousClock.Instant

    enum Outcome: Equatable { case wait, cancel, timeout, play(URL) }

    func outcome(document: Int, url: URL?, attached: Bool, now: ContinuousClock.Instant = .now) -> Outcome {
        guard let destination, self.document == document, url == source else { return .cancel }
        guard now < deadline else { return .timeout }
        return attached ? .play(destination) : .wait
    }
}
