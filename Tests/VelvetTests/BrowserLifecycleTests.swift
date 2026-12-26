import Foundation
import Playback
import Testing
@testable import Velvet

struct BrowserLifecycleTests {
    private let a = URL(string: "https://www.netflix.com/watch/100")!
    private let b = URL(string: "https://www.netflix.com/watch/200")!
    private let c = URL(string: "https://www.netflix.com/watch/300")!

    @Test func processExitRecoversInPageEpisodeRatherThanTentativeDestination() {
        var recovery = NavigationRecovery()
        let first = NSObject(), next = NSObject()
        recovery.request(a)
        recovery.start(first)
        let committed = recovery.commit(first, url: a)
        #expect(committed)
        recovery.finish(first, url: a)
        recovery.historyChanged(b)
        recovery.request(c)
        recovery.start(next)
        recovery.historyChanged(c)
        recovery.terminated()
        #expect(recovery.retryURL == b)
        #expect(!recovery.networkFailure)
        let obsoleteFailure = recovery.fail(next, error: URLError(.timedOut))
        #expect(!obsoleteFailure)
    }

    @Test func onlyCurrentNavigationMayFailOrCommit() {
        var recovery = NavigationRecovery()
        let first = NSObject(), next = NSObject()
        recovery.request(a)
        recovery.start(first)
        recovery.request(b)
        recovery.start(next)
        let obsoleteCommit = recovery.commit(first, url: a)
        #expect(!obsoleteCommit)
        let obsoleteFailure = recovery.fail(first, error: URLError(.networkConnectionLost))
        #expect(!obsoleteFailure)
        let failed = recovery.fail(next, error: URLError(.timedOut))
        #expect(failed)
        #expect(recovery.networkFailure && recovery.retryURL == b)
        recovery.request(a)
        recovery.start(first)
        #expect(!recovery.networkFailure)
        let cancelled = recovery.fail(first, error: URLError(.cancelled))
        #expect(!cancelled)
    }

    @Test(arguments: [true, false])
    func earlierCompletionCannotDiscardNextRequest(cancelled: Bool) {
        var recovery = NavigationRecovery()
        let first = NSObject(), next = NSObject()
        recovery.request(a)
        recovery.start(first)
        let committed = recovery.commit(first, url: a)
        #expect(committed)
        recovery.request(b)
        if cancelled {
            let handled = recovery.fail(first, error: URLError(.cancelled))
            #expect(!handled)
        } else { recovery.finish(first, url: a) }
        recovery.start(next)
        let failed = recovery.fail(next, error: URLError(.timedOut))
        #expect(failed)
        #expect(recovery.retryURL == b)
    }

    @Test func redirectTargetMustBeAnAllowedNetflixPage() {
        var recovery = NavigationRecovery()
        let token = NSObject()
        recovery.request(a)
        recovery.start(token)
        let redirectFailure = recovery.fail(token, error: URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: b]))
        #expect(redirectFailure)
        #expect(recovery.retryURL == b && recovery.networkFailure)
        recovery.request(c)
        recovery.start(token)
        let other = URL(string: "https://example.org/watch/1")!
        let otherFailure = recovery.fail(token, error: URLError(.badServerResponse, userInfo: [NSURLErrorFailingURLErrorKey: other]))
        #expect(otherFailure)
        #expect(recovery.retryURL == c && !recovery.networkFailure)
    }

    @Test func delayedWindowReattachmentIsBoundToOneLivePlayer() {
        let now = ContinuousClock.now
        let request = FullscreenHandoff(source: a, document: 2, destination: b, deadline: now + .seconds(5))
        #expect(request.outcome(document: 2, url: a, attached: false, now: now) == .wait)
        #expect(request.outcome(document: 2, url: a, attached: true, now: now + .seconds(1)) == .play(b))
        #expect(request.outcome(document: 2, url: a, attached: false, now: now + .seconds(5)) == .timeout)
        #expect(request.outcome(document: 3, url: a, attached: true, now: now) == .cancel)
        #expect(request.outcome(document: 2, url: c, attached: true, now: now) == .cancel)
        let normalExit = FullscreenHandoff(source: a, document: 2, destination: nil, deadline: now + .seconds(5))
        #expect(normalExit.outcome(document: 2, url: a, attached: true, now: now) == .cancel)
    }
}
