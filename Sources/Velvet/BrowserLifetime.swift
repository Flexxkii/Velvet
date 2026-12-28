import Combine
import WebKit

/// Keep the same player across Space changes, locking and minimization. Only
/// closing the original window makes the primary browser eligible for disposal.
@MainActor
final class BrowserLifetime: ObservableObject {
    @Published private(set) var browser = Browser()
    private var observation: AnyCancellable?
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private let playbackState: @MainActor (WKWebView) async -> WKMediaPlaybackState
    private(set) var cleanup: Task<Void, Never>?
    private weak var closingWindow: NSWindow?
    private weak var closedHistory: WatchHistory?
    private weak var controls: WindowControls?
    var editingSettings = false

    init(playbackState: @escaping @MainActor (WKWebView) async -> WKMediaPlaybackState = {
        await $0.requestMediaPlaybackState()
    }) {
        self.playbackState = playbackState
        observeBrowser()
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.memoryPressure() }
        }
        pressure.activate()
    }

    isolated deinit {
        pressure.cancel()
        cleanup?.cancel()
    }

    private func observeBrowser() {
        // The app scene uses the browser's lock state and command availability.
        observation = browser.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    func cancelCleanup() {
        cleanup?.cancel()
        cleanup = nil
        closingWindow = nil
        closedHistory = nil
        controls = nil
    }

    func windowClosed(_ window: NSWindow, history: WatchHistory, controls: WindowControls, delay: Duration = .seconds(300)) {
        closingWindow = window
        closedHistory = history
        self.controls = controls
        scheduleCleanup(after: delay)
    }

    func memoryPressure() {
        browser.fullscreenCatalogue?.releaseIfHidden()
        browser.homeState.discardPreviews()
        if closedHistory != nil { scheduleCleanup(after: .zero) }
    }

    private func scheduleCleanup(after delay: Duration) {
        cleanup?.cancel()
        cleanup = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, let view = self.browser.loadedView else { return }
            // A pressure event can arrive during an active stream or a window
            // transition. Keep the idle check armed until disposal or a reopen.
            defer {
                if !Task.isCancelled, self.closedHistory != nil {
                    self.scheduleCleanup(after: .seconds(300))
                }
            }
            guard self.mayDiscard else { return }
            // The window's playback sampler is stopped. Ask WebKit directly,
            // then check for a reopen or a new navigation during the request.
            let document = self.browser.document
            let url = view.url
            let state = await self.playbackState(view)
            guard !Task.isCancelled, self.mayDiscard, self.browser.loadedView === view,
                  self.browser.document == document, view.url == url,
                  state == .none || state == .paused || state == .suspended else { return }

            self.closedHistory?.browserDiscarded()
            let wasMini = self.controls?.miniPlayer == true
            self.controls?.playerChanged(active: false, hideSidebar: false)
            if wasMini { self.controls?.applyFrame() }
            self.cancelCleanup()
            self.observation = nil
            view.navigationDelegate = nil
            view.removeFromSuperview()
            // Drop the entire browser, including its observers, navigation and
            // pending callbacks. The next window goes through the normal lock gate.
            self.browser = Browser()
            self.observeBrowser()
        }
    }

    private var mayDiscard: Bool {
        !editingSettings && closedHistory != nil && closingWindow?.isVisible != true && closingWindow?.isMiniaturized != true &&
            browser.canDiscardClosedPage && browser.loadedView?.window?.isVisible != true
    }
}
