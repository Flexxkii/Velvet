import Playback
import SwiftUI
import WebKit

struct ResumePoint: Equatable, Codable {
    let path: String
    let position: Double
    let duration: Double

    init?(path: String, position: Double?, duration: Double?) {
        guard NetflixURL.isWatchPath(path),
              let position, let duration, duration.isFinite, position.isFinite,
              duration > 0, duration <= 604_800, position >= 0, position <= duration else { return nil }
        self.path = path
        self.position = position
        self.duration = duration
    }
}

extension ResumePoint {
    var valid: Bool { ResumePoint(path: path, position: position, duration: duration) != nil }
    var timestamp: String {
        let seconds = Int(position)
        let minutes = seconds / 60
        return minutes < 60 ? String(format: "%d:%02d", minutes, seconds % 60) :
            String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds % 60)
    }
}

struct RecentTitle: Equatable, Codable, Identifiable {
    let name: String
    let point: ResumePoint
    var completed: Bool? = nil
    var seasonInfo: SeasonProgress?
    var hiddenFromResume: Bool?
    var series: String {
        if seasonInfo != nil || SavedTitle(self).isEpisode, let prefix = name.components(separatedBy: " · ").first, !prefix.isEmpty {
            return "series/" + prefix.lowercased()
        }
        return id
    }
    var artwork: URL? = nil
    var id: String { point.path }
    var url: URL { Catalogue.home.url.deletingLastPathComponent().appending(path: point.path) }
    var remaining: String {
        completed == true ? "Watched" : "\(max(1, Int(ceil((point.duration - point.position) / 60)))) min left"
    }

    static func imageURL(_ value: String?) -> URL? {
        guard let value, value.count <= 1200, let url = URL(string: value),
              url.scheme == "https", let host = url.host, url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil,
              [".nflximg.net", ".nflximg.com", ".nflxso.net", ".nflxext.com"].contains(where: host.hasSuffix)
        else { return nil }
        return url
    }
}

struct SceneBookmark: Identifiable, Codable, Equatable {
    var id = UUID()
    let item: RecentTitle
    var name: String
    var folder: String?
    var notes: String?
}

/// Profile names come from Netflix’s visible catalogue. Store only a local
/// digest as the key. Never associate an unknown profile with the last viewer.
@MainActor
final class WatchHistory: ObservableObject {
    // Unlike libraryRevision (which resets library views), this tracks every
    // change that could invalidate an in-flight import or restore.
    private var editRevision = 0
    @Published private(set) var titles: [RecentTitle] = [] { didSet { editRevision += 1 } }
    @Published private(set) var bookmarks: [SceneBookmark] = [] { didSet { editRevision += 1 } }
    @Published private(set) var personal = PersonalLibrary() { didSet { editRevision += 1 } }
    @Published private var privateRequested = false
    @Published private(set) var storageIssue: ViewerStorageIssue?
    var privateViewing: Bool { privateRequested || storageIssue != nil }
    @Published private(set) var privacy = ProfilePrivacy()
    private var lastProfile: String?

    func setPrivacy(_ key: WritableKeyPath<ProfilePrivacy, Bool>, value: Bool) {
        guard let profileKey else { return }
        var updated = privacy
        updated[keyPath: key] = value
        guard persist([updated], in: .privacy, for: profileKey) else { return }
        privacy = updated
        if !privacy.saveSearches { clearProfileSearches() }
        if key == \.startPrivate && value { setPrivate(true) }
    }
    @Published private(set) var searches: [String] = []
    @Published private(set) var removedFromQueue: SavedTitle?
    private var removedIndex = 0
    @Published private(set) var deletedBookmark: (scene: SceneBookmark, index: Int)?
    @Published private(set) var hasBackup = false { didSet { editRevision += 1 } }
    @Published private(set) var libraryRevision = 0
    @Published private(set) var profileKey: String?
    var recognized: Bool { profileKey != nil }
    private var latestEpisodes: [RecentTitle] {
        var seen = Set<String>()
        return titles.filter { seen.insert($0.series).inserted && $0.hiddenFromResume != true }
    }
    var unfinished: [RecentTitle] { latestEpisodes.filter { $0.completed != true } }
    var recent: RecentTitle? { unfinished.first }
    var suggestions: [SavedTitle] {
        latestEpisodes.compactMap { title in
            guard title.completed == true, let next = title.seasonInfo?.next,
                  !titles.contains(where: { $0.id == next.id }) else { return nil }
            return next
        }
    }

    func hideFromResume(_ title: RecentTitle, hidden: Bool = true) {
        guard let index = titles.firstIndex(where: { $0.id == title.id }),
              (titles[index].hiddenFromResume == true) != hidden, snapshot() else { return }
        titles[index].hiddenFromResume = hidden ? true : nil
        save(force: true)
    }

    func rememberSeason(_ info: SeasonProgress, path: String) {
        guard !privateViewing, info.valid, let index = titles.firstIndex(where: { $0.id == path }),
              titles[index].seasonInfo != info else { return }
        titles[index].seasonInfo = info
        save(force: true)
    }
    private var lastCatalogue: Int?
    private var verifiedName: String?
    private var launchPending = true
    private let defaults: UserDefaults
    private var lastSave: RecentTitle?
    private var ignorePath: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ViewerPreferences(defaults: defaults).activate(nil)
        if defaults.object(forKey: "launchDashboard") == nil && defaults.bool(forKey: "resumeAtLaunch") {
            defaults.set(false, forKey: "launchDashboard")
        }
        if historyEnabled { ViewerStore.migrateHistory(in: defaults) }
        else if defaults.object(forKey: ViewerStore.history.rawValue) != nil ||
                    defaults.object(forKey: ViewerStore.legacyHistory) != nil {
            clear()
        }
    }

    private func persist<T: Codable>(_ values: [T], in store: ViewerStore, for key: String) -> Bool {
        guard key == profileKey else { return false }
        do {
            try store.prepare(values, for: key, in: defaults)()
            return true
        } catch {
            // Damage may have appeared since selection. Reload without flushing
            // the unsaved edits into a store that could no longer be decoded.
            load(key)
            return false
        }
    }

    // A replacement browser must establish its own profile evidence before
    // presenting a local library. Reopening must never trigger launch autoplay.
    func browserDiscarded() {
        verifiedName = nil
        lastCatalogue = nil
        launchPending = false
        select(profile: nil)
    }

    func select(profile: String?) {
        let name = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = name.isEmpty ? nil : ViewerPreferences(defaults: defaults).storageKey(for: name)
        guard key != (profileKey ?? storageIssue?.profile) else { return }
        save()
        load(key)
    }

    private func load(_ key: String?) {
        let records = key.map { ViewerRecords($0, in: defaults) }
        let issue = key.flatMap { profile -> ViewerStorageIssue? in
            guard let records, !records.damage.isEmpty else { return nil }
            return ViewerStorageIssue(profile: profile, damage: records.damage)
        }
        let active = issue == nil ? key : nil
        ViewerPreferences(defaults: defaults).activate(active)
        profileKey = active
        storageIssue = issue
        searches = []
        clearUndo()
        lastSave = nil
        ignorePath = nil
        titles = []
        bookmarks = []
        personal = PersonalLibrary()
        hasBackup = false
        privacy = issue == nil ? ProfilePrivacy() :
            ProfilePrivacy(startPrivate: true, hideInactive: true, saveSearches: false)
        guard let key = active, let records else { return }
        privacy = records.privacy
        if lastProfile != key && privacy.startPrivate { setPrivate(true) }
        lastProfile = key
        searches = privacy.saveSearches ? records.searches : []
        personal = records.personal
        personal.normalizeLegacyEpisodes()
        hasBackup = records.backup != nil
        titles = Array(records.titles.filter { $0.point.valid }.prefix(20))
        lastSave = titles.first
        bookmarks = records.bookmarks.filter { $0.item.point.valid }
    }

    func retryStorage() {
        guard let issue = storageIssue else { return }
        load(issue.profile)
    }

    func recoverStorage(_ issue: ViewerStorageIssue) {
        guard storageIssue == issue else { return }
        let current = ViewerRecords(issue.profile, in: defaults)
        if current.damage == issue.damage {
            for failure in issue.damage {
                do {
                    try failure.store.reset(issue.profile, entireStore: failure.entireStore, in: defaults)
                    if failure.store == .history && historyEnabled { ViewerStore.migrateHistory(in: defaults) }
                } catch { break }
            }
        }
        load(issue.profile)
    }

    func setPrivate(_ enabled: Bool) {
        guard storageIssue == nil, privateRequested != enabled else { return }
        if enabled { save() }
        privateRequested = enabled
        clearUndo()
    }

    private func clearUndo() {
        removedFromQueue = nil
        deletedBookmark = nil
    }

    func recordSearch(_ raw: String) {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recognized, privacy.saveSearches, !privateViewing, !term.isEmpty, term.count <= 200,
              defaults.object(forKey: "rememberSearches") as? Bool ?? true else { return }
        updateSearches([term] + searches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }.prefix(9))
    }

    func forgetSearch(_ term: String) { updateSearches(searches.filter { $0 != term }) }

    private func updateSearches(_ list: [String]) {
        guard let profileKey else { return }
        if persist(list, in: .searches, for: profileKey) { searches = list }
    }

    func clearProfileSearches() {
        guard let profileKey else { return }
        ViewerStore.searches.eraseRecovery(for: profileKey, in: defaults)
        updateSearches([])
    }

    func clearSearches() {
        searches = []
        ViewerStore.searches.erase(in: defaults)
        if storageIssue?.damage.contains(where: { $0.store == .searches }) == true { retryStorage() }
    }

    func clear(whileWatching path: String? = nil) {
        ViewerStore.history.erase(in: defaults)
        defaults.removeObject(forKey: ViewerStore.legacyHistory)
        clearBackups()
        if storageIssue?.damage.contains(where: { $0.store == .history }) == true { retryStorage() }
        titles = []
        ignorePath = path
        lastSave = nil
        launchPending = false
    }

    /// Display names are not account identifiers. At a sign-in boundary
    /// another account could reuse a name, so retire all account-local data.
    func signedOut() {
        select(profile: nil)
        verifiedName = nil
        eraseViewerData()
    }

    func eraseViewerData(whileWatching path: String? = nil) {
        libraryRevision += 1
        clear(whileWatching: path)
        clearSearches()
        clearUndo()
        bookmarks = []
        personal = PersonalLibrary()
        privacy = ProfilePrivacy()
        lastProfile = nil
        let prefs = ViewerPreferences(defaults: defaults)
        prefs.erase()
        prefs.activate(profileKey)
        storageIssue = nil
        ViewerStore.privacy.erase(in: defaults)
        ViewerStore.bookmarks.erase(in: defaults)
        ViewerStore.personal.erase(in: defaults)
        let prefixes = [LanguageChoice.audioKey(""), LanguageChoice.subtitleKey("")]
        for key in defaults.dictionaryRepresentation().keys where prefixes.contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    func remove(_ item: RecentTitle, watching: String?) {
        guard titles.contains(where: { $0.id == item.id }) else { return }
        if watching == item.id { ignorePath = item.id }
        guard snapshot() else { return }
        titles.removeAll { $0.id == item.id }
        save(force: true)
    }

    func updateBookmark(_ scene: SceneBookmark, remove: Bool = false) {
        guard let profileKey, scene.item.point.valid else { return }
        var updated = bookmarks
        if remove {
            guard let index = updated.firstIndex(of: scene) else { return }
            deletedBookmark = (updated.remove(at: index), index)
        } else {
            deletedBookmark = nil
            if let index = updated.firstIndex(where: { $0.id == scene.id }) { updated[index] = scene }
            else { updated.insert(scene, at: 0) }
        }
        guard snapshot(), persist(updated, in: .bookmarks, for: profileKey) else { return }
        bookmarks = updated
    }

    func discardBookmarkUndo() {
        if deletedBookmark != nil { deletedBookmark = nil }
    }

    func undoBookmarkDeletion(_ id: UUID) {
        guard let profileKey, let deleted = deletedBookmark, deleted.scene.id == id else { return }
        deletedBookmark = nil
        guard deleted.index <= bookmarks.count, !bookmarks.contains(where: { $0.id == id }) else { return }
        var updated = bookmarks
        updated.insert(deleted.scene, at: deleted.index)
        guard snapshot(), persist(updated, in: .bookmarks, for: profileKey) else { return }
        bookmarks = updated
    }

    var archive: LibraryArchive { .init(titles: titles, bookmarks: bookmarks, personal: personal) }

    @discardableResult
    func snapshot() -> Bool {
        guard let profileKey, defaults.bool(forKey: "libraryBackups") else { return true }
        guard persist([archive], in: .backups, for: profileKey) else { return false }
        hasBackup = true
        return true
    }

    func clearBackups() {
        ViewerStore.backups.erase(in: defaults)
        hasBackup = false
        if storageIssue?.damage.contains(where: { $0.store == .backups }) == true { retryStorage() }
    }

    private var historyEnabled: Bool { defaults.object(forKey: "rememberTitles") as? Bool ?? true }

    func restoreBackup(for key: String, allowed: () -> Bool) async throws {
        guard key == profileKey else { throw LibraryError.profileChanged }
        let backups: [LibraryArchive] = try ViewerStore.backups.read(key, in: defaults)
        guard let backup = backups.first else { throw LibraryError.invalid }
        try await replaceLibrary(.restore(backup), for: key, allowed: allowed)
    }

    func importArchive(_ incoming: LibraryArchive, for key: String, allowed: () -> Bool) async throws {
        try await replaceLibrary(.merge(incoming), for: key, allowed: allowed)
    }

    private func replaceLibrary(_ change: LibraryArchive.Change, for key: String, allowed: () -> Bool) async throws {
        guard key == profileKey, allowed() else { throw LibraryError.profileChanged }
        let revision = editRevision
        let enabled = historyEnabled
        let result = try await change.prepare(current: archive, historyEnabled: enabled)
        try Task.checkCancellation()
        guard key == profileKey, allowed() else { throw LibraryError.profileChanged }
        guard revision == editRevision, enabled == historyEnabled else { throw LibraryError.libraryChanged }
        guard let merged = result else { return }
        do {
            let saveTitles = try ViewerStore.history.prepare(merged.titles, for: key, in: defaults)
            let saveBookmarks = try ViewerStore.bookmarks.prepare(merged.bookmarks, for: key, in: defaults)
            let savePersonal = try ViewerStore.personal.prepare(
                merged.personal == PersonalLibrary() ? [] : [merged.personal], for: key, in: defaults)
            guard snapshot() else { throw LibraryError.libraryChanged }
            saveTitles()
            saveBookmarks()
            savePersonal()
        } catch {
            if profileKey == key { load(key) }
            throw LibraryError.libraryChanged
        }
        libraryRevision += 1
        clearUndo()
        titles = merged.titles
        lastSave = titles.first
        bookmarks = merged.bookmarks
        personal = merged.personal
    }

    func edit(_ change: (inout PersonalLibrary) -> Void) {
        guard let profileKey else { return }
        var updated = personal
        change(&updated)
        guard updated != personal else { return }
        guard snapshot(), persist(updated == PersonalLibrary() ? [] : [updated], in: .personal, for: profileKey) else { return }
        personal = updated
    }

    func toggle(_ item: SavedTitle, in section: LibrarySection) {
        if section == .queue, let index = personal.queue.firstIndex(where: { $0.id == item.id }) {
            removedIndex = index
            removedFromQueue = personal.queue[index]
        } else if section == .queue && removedFromQueue?.id == item.id { removedFromQueue = nil }
        edit { $0.toggle(item, in: section) }
    }

    func enqueue(_ item: SavedTitle, at placement: PersonalLibrary.Placement) {
        if removedFromQueue?.id == item.id { removedFromQueue = nil }
        edit { $0.enqueue(item, at: placement) }
    }

    func undoRemoval() {
        guard let item = removedFromQueue else { return }
        removedFromQueue = nil
        guard !personal.queue.contains(where: { $0.id == item.id }) else { return }
        let index = min(removedIndex, personal.queue.count)
        edit { $0.queue.insert(item, at: index) }
    }

    func moveQueue(from offsets: IndexSet, to target: Int) {
        guard offsets.allSatisfy(personal.queue.indices.contains), (0...personal.queue.count).contains(target) else { return }
        edit { $0.queue.move(fromOffsets: offsets, toOffset: target) }
    }

    func beginPlayback(_ path: String) {
        guard !privateViewing else { return }
        edit { $0.queue.removeAll { $0.id == path } }
    }

    func complete(_ path: String) {
        guard !privateViewing, let index = titles.firstIndex(where: { $0.id == path }), titles[index].completed != true else { return }
        titles[index].completed = true
        save(force: true)
    }

    func record(path: String, title: String?, sample: Reading, artwork: String? = nil) {
        guard recognized, historyEnabled, !privateViewing, ignorePath != path else { return }
        let previous = titles.first { $0.id == path }
        if sample.state == "Ended" { complete(path); return }
        guard sample.playingVideo || (sample.state == "Paused" && titles.first?.id == path),
              let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
              point.position >= 1, let title, !title.isEmpty else { return }
        if previous?.completed == true && (!sample.playingVideo || point.position >= point.duration) { return }
        let item = RecentTitle(name: String(title.prefix(180)), point: point,
                               seasonInfo: previous?.seasonInfo, hiddenFromResume: previous?.hiddenFromResume,
                               artwork: RecentTitle.imageURL(artwork) ?? previous?.artwork)
        guard titles.first != item else { return }
        if titles.first?.id != path && !snapshot() { return }
        titles = [item] + titles.lazy.filter { $0.id != path }.prefix(19)
        if lastSave?.id != path || lastSave?.name != item.name || sample.state == "Paused" ||
            abs(point.position - (lastSave?.point.position ?? -10)) >= 5 { save() }
    }

    func save(force: Bool = false) {
        guard let profileKey, force || titles.first != lastSave else { return }
        if persist(titles, in: .history, for: profileKey) { lastSave = titles.first }
    }

    struct Page: Equatable {
        let url: URL?
        let document: Int
        let loading: Bool
        let enabled: Bool
    }

    // An update may arrive before Netflix identifies the profile. Preserve
    // the viewer’s launch choice until the sheet closes and we can route it.
    func consumeLaunch(ready: Bool, sheet: AppSheet?) -> Bool {
        guard launchPending, ready, sheet != .updates else { return false }
        launchPending = false
        return true
    }

    func identify(_ page: Page, in browser: Browser, mayResume: @MainActor () -> Bool) async {
        if !page.enabled {
            if defaults.object(forKey: ViewerStore.history.rawValue) != nil ||
               defaults.object(forKey: ViewerStore.legacyHistory) != nil { clear() }
        }
        guard let url = page.url else { return }
        if NetflixURL.isPlayer(url) {
            launchPending = false
            if ignorePath != url.path { ignorePath = nil }
            return
        }
        save()
        ignorePath = nil
        guard url.host == "www.netflix.com",
              ["/browse", "/search", "/latest", "/games", "/title"].contains(where: {
                  url.path == $0 || url.path.hasPrefix($0 + "/")
              }) else {
            select(profile: nil)
            launchPending = false
            verifiedName = nil
            if !page.loading, url.host == "www.netflix.com",
               let last = url.pathComponents.last?.lowercased(), ["login", "logout", "signout"].contains(last) {
                browser.resetBrowsing()
                signedOut()
            }
            return
        }
        // The outgoing preview can emit a final loading event before /watch
        // is committed. A fresh catalogue document still requires verification.
        if page.loading, lastCatalogue == page.document, let target = browser.cataloguePlayback,
           target.profile == profileKey, target.expires > .now { return }
        if page.loading || lastCatalogue != page.document {
            lastCatalogue = page.document
            select(profile: nil)
        }
        if url.path != "/browse" { launchPending = false }
        guard !page.loading else { return }
        let deadline = ContinuousClock.now + .seconds(10)
        while !Task.isCancelled {
            let evidence = try? await browser.webView.callAsyncJavaScript(
                Self.profileEvidence, arguments: ["name": verifiedName ?? ""], in: nil, contentWorld: .defaultClient) as? [String: Any]
            guard !Task.isCancelled, browser.document == page.document, browser.url == url else { return }
            let prefs = ViewerPreferences(defaults: defaults)
            let avatar = evidence?["avatar"] as? String
            if let choices = evidence?["choices"] as? [[String: String]] {
                prefs.observePicker(choices)
                browser.resetBrowsing()
                verifiedName = nil
                select(profile: nil)
                if browser.library != nil { browser.closeLibrary() }
            } else if let profile = evidence?["active"] as? String, !profile.isEmpty {
                verifiedName = profile
                if let others = evidence?["others"] as? [[String: String]], !others.isEmpty {
                    prefs.observePicker(others + [["name": profile, "avatar": avatar ?? ""]])
                }
                select(profile: prefs.identity(profile, avatar: avatar))
            } else {
                if evidence?["conflict"] as? Bool == true { verifiedName = nil }
                select(profile: nil)
            }
            let dashboard = defaults.object(forKey: "launchDashboard") as? Bool ?? true
            let ready = recognized || (!dashboard && ContinuousClock.now >= deadline)
            if consumeLaunch(ready: ready, sheet: browser.sheet) {
                if recognized, mayResume(), dashboard {
                    browser.showLibrary(.home)
                } else if !privateViewing, let recent, defaults.bool(forKey: "resumeAtLaunch"), mayResume() {
                    browser.resume(recent)
                    return
                }
            }
            if !privateViewing, let key = profileKey, titles.contains(where: { $0.artwork == nil }) {
                let names = titles.filter { $0.artwork == nil }.map { $0.name.components(separatedBy: " · ")[0] }
                let images = try? await browser.webView.callAsyncJavaScript(
                    Self.catalogueImages, arguments: ["names": names], in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled, browser.document == page.document, browser.url == url, key == profileKey else { return }
                if !privateViewing, let images { addArtwork(images) }
            }
            // Profile pickers can change within the same catalogue URL.
            do { try await Task.sleep(for: recognized ? .seconds(4) : .seconds(1)) }
            catch { return }
        }
    }

    private func addArtwork(_ images: [String: String]) {
        guard !images.isEmpty else { return }
        var updated = titles
        for index in updated.indices where updated[index].artwork == nil {
            let name = updated[index].name.components(separatedBy: " · ")[0]
            updated[index].artwork = RecentTitle.imageURL(images[name])
        }
        if updated != titles {
            titles = updated
            save(force: true)
        }
    }

    // Only keep unsigned Netflix image URLs for matching rendered cards.
    // Never store the Netflix navigation link, analytics fields or cookies.
    static let catalogueImages = #"""
        if (location.origin !== 'https://www.netflix.com' ||
            !/^\/(browse|search|latest|title)(\/|$)/.test(location.pathname)) return {};
        const images = {};
        for (const img of document.querySelectorAll('a[aria-label] img,a[href*="jbv="] img,.title-card img,[data-uia="title-card"] img,.slider-item a img')) {
            if (!img.complete || !img.naturalWidth || !img.getClientRects().length ||
                getComputedStyle(img).visibility !== 'visible') continue;
            const card = img.closest('a') || img.closest('.title-card');
            if (!card || card.closest('nav,header') || img.naturalWidth < 100) continue;
            const title = [card?.getAttribute('aria-label'),img.alt,card?.querySelector('.fallback-text')?.innerText]
                .map(s => s?.trim()).find(s => s && names.includes(s));
            if (!title) continue;
            const url = new URL(img.currentSrc || img.src,location.href);
            if (!/^https:\/\/[\w.-]+\.nflx(?:img\.(?:net|com)|so\.net|ext\.com)\//i.test(url.href) ||
                url.hash || url.href.length > 1200 || (url.search && !/^\?r=[a-f0-9]{1,8}$/i.test(url.search))) continue;
            images[title] = url.origin + url.pathname;
        }
        return images;
        """#

}

struct ContinueWatchingRow: View {
    let item: RecentTitle
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.name).font(.callout.weight(.medium))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: item.point.position, total: item.point.duration)
                        .progressViewStyle(.linear).controlSize(.small)
                    Text(item.remaining).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Resume \(item.name), \(item.remaining)")
        .help("Resume \(item.name)")
    }
}
