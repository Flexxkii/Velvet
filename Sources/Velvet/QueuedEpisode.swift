import Playback
import WebKit

/// If Netflix omits a watch link, keep a reference to the visible episode
/// inside its original series. Revalidate it against a fresh menu on playback.
struct EpisodeReference: Equatable, Codable {
    let season: String
    let number: String
    let title: String
    var valid: Bool {
        season.count <= 120 && !number.isEmpty && number.count <= 12 && !title.isEmpty && title.count <= 240
    }
    var id: String {
        [season, number, title].map {
            let component = $0.precomposedStringWithCanonicalMapping
            return "\(component.utf8.count):\(component)"
        }.joined()
    }
    func match(in menu: EpisodeReadout) -> EpisodeReadout.Episode? {
        guard menu.season == season else { return nil }
        let matches = menu.episodes.filter { $0.number == number && $0.title == title }
        return matches.count == 1 ? matches.first : nil
    }

    func confirmsCurrent(in menu: EpisodeReadout?, path: String) -> Bool {
        guard valid, !season.isEmpty, NetflixURL.isWatchPath(path),
              let menu, menu.available, menu.episodes.filter(\.current).count == 1,
              let playing = match(in: menu), playing.current else { return false }
        return playing.watchPath == nil || playing.watchPath == path
    }
}

struct EpisodeRequest: Identifiable {
    let id = UUID()
    let item: SavedTitle
    let profile: String
    let document: Int
    let expires = ContinuousClock.now + .seconds(25)

    /// A URL change can also come from autoplay. A linkless selection needs
    /// independent evidence from the player that actually received the change.
    func confirmedSelection(target: EpisodeReadout.Episode, path: String, document: Int,
                            currentMenu: EpisodeReadout?) -> EpisodeSelection? {
        guard let reference = item.episode, reference.number == target.number, reference.title == target.title,
              document == self.document || document == self.document + 1,
              target.current ? (path == item.path && document == self.document) : path != item.path,
              ContinuousClock.now < expires else { return nil }
        if let watchPath = target.watchPath {
            guard watchPath == path else { return nil }
        } else if !reference.confirmsCurrent(in: currentMenu, path: path) { return nil }
        return EpisodeSelection(id: item.id, path: path, profile: profile, document: document)
    }
}

struct EpisodeSelection {
    let id: String
    let path: String
    let profile: String
    let document: Int
    let expires = ContinuousClock.now + .seconds(20)

    func matches(path: String, profile: String?, document: Int) -> Bool {
        self.path == path && self.profile == profile && self.document == document && .now < expires
    }
}

extension Browser {
    // A route change can precede the new video. Retry until a player responds,
    // never past conflicting evidence. Do not select or change seasons here.
    func currentEpisodeMenu(path: String, while valid: () -> Bool) async -> EpisodeReadout? {
        let token = UUID().uuidString
        let deadline = ContinuousClock.now + .seconds(5)
        defer {
            webView.callAsyncJavaScript(EpisodeReadout.close, arguments: ["token": token],
                                        in: nil, in: .defaultClient, completionHandler: nil)
        }
        while valid() && ContinuousClock.now < deadline {
            let result = try? await webView.callAsyncJavaScript(EpisodeReadout.script, arguments: [
                "token": token, "expectedPath": path, "action": "open", "strictCurrent": true
            ], in: nil, contentWorld: .defaultClient) as? String
            guard valid() else { return nil }
            if let result { return try? JSONDecoder().decode(EpisodeReadout.self, from: Data(result.utf8)) }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return nil }
        }
        return nil
    }

    func openEpisode(_ item: SavedTitle, history: WatchHistory) {
        guard item.valid, item.episode != nil, let profile = history.profileKey else { return }
        if isPlayer && url?.path == item.path { closeLibrary() }
        episodeSelection = nil
        cancelPendingSeek()
        let reuse = url?.path == item.path && canShowInfo && !loading
        if !reuse { load(item.url) }
        episodeRequest = EpisodeRequest(item: item, profile: profile, document: document + (reuse ? 0 : 1))
    }

    func resolveEpisode(_ request: EpisodeRequest, history: WatchHistory, session: PlaybackSession) async {
        let token = request.id.uuidString
        let path = request.item.path
        var expectedPath = path
        var expectedDocument = request.document
        guard let reference = request.item.episode else { return }
        func permitted() -> Bool {
            !Task.isCancelled && episodeRequest?.id == request.id && history.profileKey == request.profile &&
                !session.system.isLocked && !session.offline && library == nil && sheet == nil &&
                failure == nil && ContinuousClock.now < request.expires
        }
        func ready() -> Bool {
            permitted() && !loading && document == expectedDocument && requestedPath == expectedPath &&
                webView.url?.path == expectedPath && canShowInfo && webView.window?.isKeyWindow == true
        }
        var selected = false
        defer {
            webView.callAsyncJavaScript(EpisodeReadout.close, arguments: ["token": token],
                                        in: nil, in: .defaultClient, completionHandler: nil)
            if episodeRequest?.id == request.id {
                episodeRequest = nil
                if !selected, requestedPath == expectedPath, !Task.isCancelled {
                    showNotice("Couldn’t confirm the queued episode. Choose it in Episodes (⌘E).")
                }
            }
        }
        while permitted() && document <= request.document {
            if ready() && (session.reading.playingVideo || session.reading.state == "Paused" || session.reading.state == "Ended") {
                break
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        guard ready() else { return }
        pausePlayback()
        func perform(_ action: String, selection: String = "") async -> String? {
            guard ready() else { return nil }
            return try? await webView.callAsyncJavaScript(EpisodeReadout.script, arguments: [
                "token": token, "expectedPath": expectedPath, "action": action,
                "season": reference.season, "selection": selection, "strictCurrent": true
            ], in: nil, contentWorld: .defaultClient) as? String
        }
        func read(_ action: String) async -> EpisodeReadout? {
            guard let text = await perform(action), ready() else { return nil }
            return try? JSONDecoder().decode(EpisodeReadout.self, from: Data(text.utf8))
        }
        let initialMenu = await read("open")
        var menu = initialMenu
        if menu?.season != reference.season || menu?.choosingSeason == true {
            if menu?.hasSeasonList == true && menu?.choosingSeason == false { menu = await read("seasons") }
            guard menu?.seasons.contains(reference.season) == true else { return }
            menu = await read("season")
        }
        guard let menu, let target = reference.match(in: menu), ready() else { return }
        var currentMenu = initialMenu
        if !target.current {
            guard target.enabled, await perform("play", selection: target.id) == "selected", permitted() else { return }
            // Netflix may update the URL before the menu action returns. Bind the
            // queue entry to the resulting player, never a later navigation.
            for _ in 0..<50 {
                guard permitted() else { return }
                if requestedPath != path && !loading { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard let destination = requestedPath, destination != path,
                  document == request.document || document == request.document + 1 else { return }
            expectedPath = destination
            expectedDocument = document
            if target.watchPath == nil {
                currentMenu = await currentEpisodeMenu(path: destination, while: ready)
            }
        }
        guard ready(), let selection = request.confirmedSelection(target: target, path: expectedPath,
            document: expectedDocument, currentMenu: currentMenu) else { return }
        if target.current { transport(.play) }
        selected = true
        episodeSelection = selection
    }

    @discardableResult
    func consumeEpisode(path: String, history: WatchHistory) -> Bool {
        guard let selection = episodeSelection else { return false }
        episodeSelection = nil
        guard !history.privateViewing, selection.matches(path: path, profile: history.profileKey, document: document)
        else { return false }
        history.beginPlayback(selection.id)
        return true
    }
}
