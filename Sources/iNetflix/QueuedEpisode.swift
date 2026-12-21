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
    var id: String { [season, number, title].map { "\($0.utf8.count):\($0)" }.joined() }
    func match(in menu: EpisodeReadout) -> EpisodeReadout.Episode? {
        guard menu.season == season else { return nil }
        let matches = menu.episodes.filter { $0.number == number && $0.title == title }
        return matches.count == 1 ? matches.first : nil
    }
}

struct EpisodeRequest: Identifiable {
    let id = UUID()
    let item: SavedTitle
    let profile: String
    let document: Int
    let expires = ContinuousClock.now + .seconds(25)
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
        guard let reference = request.item.episode else { return }
        func permitted() -> Bool {
            !Task.isCancelled && episodeRequest?.id == request.id && history.profileKey == request.profile &&
                !session.system.isLocked && !session.offline && library == nil && sheet == nil &&
                failure == nil && ContinuousClock.now < request.expires
        }
        func ready() -> Bool {
            permitted() && !loading && document == request.document && requestedPath == path &&
                webView.url?.path == path && canShowInfo && webView.window?.isKeyWindow == true
        }
        var selected = false
        defer {
            webView.callAsyncJavaScript(EpisodeReadout.close, arguments: ["token": token],
                                        in: nil, in: .defaultClient, completionHandler: nil)
            if episodeRequest?.id == request.id {
                episodeRequest = nil
                if !selected, requestedPath == path {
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
                "token": token, "expectedPath": path, "action": action,
                "season": reference.season, "selection": selection
            ], in: nil, contentWorld: .defaultClient) as? String
        }
        func read(_ action: String) async -> EpisodeReadout? {
            guard let text = await perform(action), ready() else { return nil }
            return try? JSONDecoder().decode(EpisodeReadout.self, from: Data(text.utf8))
        }
        var menu = await read("open")
        if menu?.season != reference.season || menu?.choosingSeason == true {
            if menu?.hasSeasonList == true && menu?.choosingSeason == false { menu = await read("seasons") }
            guard menu?.seasons.contains(reference.season) == true else { return }
            menu = await read("season")
        }
        guard let menu, let target = reference.match(in: menu), ready() else { return }
        if target.current {
            transport(.play)
        } else {
            guard target.enabled, await perform("play", selection: target.id) == "selected", permitted() else { return }
            // Netflix may update the URL before the menu action returns. Bind the
            // queue entry to the resulting player, never a later navigation.
            for _ in 0..<50 {
                guard permitted() else { return }
                if requestedPath != path && !loading { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard requestedPath != path else { return }
        }
        guard permitted(), let destination = requestedPath, destination == webView.url?.path,
              !loading, canShowInfo, document <= request.document + 1,
              target.watchPath == nil || target.watchPath == destination else { return }
        selected = true
        episodeSelection = EpisodeSelection(id: request.item.id, path: destination, profile: request.profile, document: document)
    }

    func consumeEpisode(path: String, history: WatchHistory) {
        guard let selection = episodeSelection else { return }
        episodeSelection = nil
        guard selection.matches(path: path, profile: history.profileKey, document: document) else { return }
        history.beginPlayback(selection.id)
    }
}
