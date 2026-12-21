import Playback
import SwiftUI
import WebKit

struct ResumePoint: Equatable, Codable {
    let path: String
    let position: Double
    let duration: Double

    init?(path: String, position: Double?, duration: Double?) {
        guard path.wholeMatch(of: /\/watch\/[0-9]{1,16}/) != nil,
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
    @Published private(set) var privateViewing = false
    @Published private(set) var privacy = ProfilePrivacy()
    private static let privacyKey = "profilePrivacy.v1"
    private var lastProfile: String?

    func setPrivacy(_ key: WritableKeyPath<ProfilePrivacy, Bool>, value: Bool) {
        guard let profileKey else { return }
        privacy[keyPath: key] = value
        var records: [String: [ProfilePrivacy]] = read(Self.privacyKey)
        records[profileKey] = [privacy]
        write(records, key: Self.privacyKey)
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
        guard let index = titles.firstIndex(where: { $0.id == title.id }) else { return }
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
    private static let searchKey = "recentSearches.v1"
    private static let key = "recentTitles.v2"
    private static let bookmarkKey = "sceneBookmarks.v1"
    private static let personalKey = "personalLibrary.v1"
    private static let backupKey = "libraryBackups.v1"
    private var lastSave: RecentTitle?
    private var ignorePath: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ViewerPreferences(defaults: defaults).activate(nil)
        if defaults.object(forKey: "launchDashboard") == nil && defaults.bool(forKey: "resumeAtLaunch") {
            defaults.set(false, forKey: "launchDashboard")
        }
        if let old = defaults.data(forKey: "recentTitles.v1"),
           let records = try? JSONDecoder().decode([String: RecentTitle].self, from: old) {
            if defaults.data(forKey: Self.key) == nil {
                write(records.filter { $0.value.point.valid }.mapValues { [$0] }, key: Self.key)
            }
            defaults.removeObject(forKey: "recentTitles.v1")
        }
    }

    private func read<T: Codable>(_ key: String) -> [String: [T]] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: [T]].self, from: data)) ?? [:]
    }

    private func write<T: Codable>(_ records: [String: [T]], key: String) {
        let values = records.filter { !$0.value.isEmpty }
        if values.isEmpty { defaults.removeObject(forKey: key) }
        else if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: key) }
    }

    func select(profile: String?) {
        let name = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = name.isEmpty ? nil : ViewerPreferences.digest(name)
        guard key != profileKey else { return }
        save()
        ViewerPreferences(defaults: defaults).activate(key)
        profileKey = key
        searches = []
        clearUndo()
        lastSave = nil
        ignorePath = nil
        titles = []
        bookmarks = []
        personal = PersonalLibrary()
        hasBackup = false
        privacy = ProfilePrivacy()
        guard let key else { return }
        let preferences: [String: [ProfilePrivacy]] = read(Self.privacyKey)
        privacy = preferences[key]?.first ?? ProfilePrivacy()
        if lastProfile != key && privacy.startPrivate { setPrivate(true) }
        lastProfile = key
        let previous: [String: [String]] = read(Self.searchKey)
        searches = privacy.saveSearches ? previous[key] ?? [] : []
        let libraries: [String: [PersonalLibrary]] = read(Self.personalKey)
        personal = libraries[key]?.first ?? PersonalLibrary()
        let backups: [String: [LibraryArchive]] = read(Self.backupKey)
        hasBackup = backups[key]?.first != nil
        let records: [String: [RecentTitle]] = read(Self.key)
        titles = Array((records[key] ?? []).filter { $0.point.valid }.prefix(20))
        lastSave = titles.first
        let scenes: [String: [SceneBookmark]] = read(Self.bookmarkKey)
        bookmarks = scenes[key]?.filter { $0.item.point.valid } ?? []
    }

    func setPrivate(_ enabled: Bool) {
        guard privateViewing != enabled else { return }
        if enabled { save() }
        privateViewing = enabled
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
        searches = list
        var records: [String: [String]] = read(Self.searchKey)
        records[profileKey] = list
        write(records, key: Self.searchKey)
    }

    func clearProfileSearches() { updateSearches([]) }

    func clearSearches() {
        searches = []
        defaults.removeObject(forKey: Self.searchKey)
    }

    func clear(whileWatching path: String? = nil) {
        clearBackups()
        defaults.removeObject(forKey: Self.key)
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
        defaults.removeObject(forKey: Self.privacyKey)
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.personalKey)
        let prefixes = [LanguageChoice.audioKey(""), LanguageChoice.subtitleKey("")]
        for key in defaults.dictionaryRepresentation().keys where prefixes.contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    func remove(_ item: RecentTitle, watching: String?) {
        guard titles.contains(where: { $0.id == item.id }) else { return }
        if watching == item.id { ignorePath = item.id }
        snapshot()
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
        snapshot()
        bookmarks = updated
        saveBookmarks(profileKey)
    }

    func discardBookmarkUndo() {
        if deletedBookmark != nil { deletedBookmark = nil }
    }

    func undoBookmarkDeletion(_ id: UUID) {
        guard let profileKey, let deleted = deletedBookmark, deleted.scene.id == id else { return }
        deletedBookmark = nil
        guard deleted.index <= bookmarks.count, !bookmarks.contains(where: { $0.id == id }) else { return }
        snapshot()
        bookmarks.insert(deleted.scene, at: deleted.index)
        saveBookmarks(profileKey)
    }

    private func saveBookmarks(_ key: String) {
        var scenes: [String: [SceneBookmark]] = read(Self.bookmarkKey)
        scenes[key] = bookmarks
        write(scenes, key: Self.bookmarkKey)
    }

    var archive: LibraryArchive { .init(titles: titles, bookmarks: bookmarks, personal: personal) }

    func snapshot() {
        guard let profileKey, defaults.bool(forKey: "libraryBackups") else { return }
        var backups: [String: [LibraryArchive]] = read(Self.backupKey)
        backups[profileKey] = [archive]
        write(backups, key: Self.backupKey)
        hasBackup = true
    }

    func clearBackups() {
        defaults.removeObject(forKey: Self.backupKey)
        hasBackup = false
    }

    private var historyEnabled: Bool { defaults.object(forKey: "rememberTitles") as? Bool ?? true }

    func restoreBackup(for key: String, allowed: () -> Bool) async throws {
        guard let data = defaults.data(forKey: Self.backupKey) else { throw LibraryError.invalid }
        try await replaceLibrary(.restore(data, profile: key), for: key, allowed: allowed)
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
        snapshot()
        libraryRevision += 1
        clearUndo()
        titles = merged.titles
        bookmarks = merged.bookmarks
        personal = merged.personal
        save(force: true)
        saveBookmarks(key)
        savePersonal(key)
    }

    private func savePersonal(_ key: String) {
        var libraries: [String: [PersonalLibrary]] = read(Self.personalKey)
        libraries[key] = personal == PersonalLibrary() ? [] : [personal]
        write(libraries, key: Self.personalKey)
    }

    func edit(_ change: (inout PersonalLibrary) -> Void) {
        guard let profileKey else { return }
        var updated = personal
        change(&updated)
        guard updated != personal else { return }
        snapshot()
        personal = updated
        savePersonal(profileKey)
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
        guard recognized, !privateViewing, ignorePath != path else { return }
        let previous = titles.first { $0.id == path }
        if sample.state == "Ended" { complete(path); return }
        guard sample.playingVideo || (sample.state == "Paused" && titles.first?.id == path),
              let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
              point.position >= 1, let title, !title.isEmpty else { return }
        let item = RecentTitle(name: String(title.prefix(180)), point: point,
                               seasonInfo: previous?.seasonInfo, hiddenFromResume: previous?.hiddenFromResume,
                               artwork: RecentTitle.imageURL(artwork) ?? previous?.artwork)
        guard titles.first != item else { return }
        if titles.first?.id != path { snapshot() }
        titles = [item] + titles.lazy.filter { $0.id != path }.prefix(19)
        if lastSave?.id != path || lastSave?.name != item.name || sample.state == "Paused" ||
            abs(point.position - (lastSave?.point.position ?? -10)) >= 5 { save() }
    }

    func save(force: Bool = false) {
        guard let profileKey, force || titles.first != lastSave else { return }
        var records: [String: [RecentTitle]] = read(Self.key)
        records[profileKey] = titles
        write(records, key: Self.key)
        lastSave = titles.first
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
            if defaults.object(forKey: Self.key) != nil { clear() }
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

    static let matchesProfile = #"""
        if (location.origin !== 'https://www.netflix.com' ||
            !/^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname)) return false;
        const shown = node => node && node.getClientRects().length && getComputedStyle(node).visibility === 'visible';
        if ([...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"]')].some(shown)) return false;
        const nav = document.querySelector('nav[data-uia="navigation"], header, .pinning-header');
        if (!shown(nav)) return false;
        const trigger = [...nav.querySelectorAll('button[aria-haspopup],[role=button][aria-haspopup],.account-dropdown-button,[data-uia="profile"]')]
            .filter(button => shown(button) && !button.closest('[role="menu"],[role="menuitem"],[role="listbox"],[data-uia*="switch"]'))
            .filter(button => button.querySelector('img') || button.matches('[data-uia*="profile"], .account-dropdown-button'));
        const labels = button => {
            const explicit = button.getAttribute('aria-label')?.trim();
            if (explicit) return [explicit];
            const ids = (button.getAttribute('aria-labelledby') || '').split(/\s+/);
            return [ids.map(id => document.getElementById(id)?.textContent || '').join(' ').trim(),
                    button.querySelector('img')?.alt?.trim(), button.textContent.trim()];
        };
        return !!name && trigger.filter(button => labels(button).includes(name)).length === 1;
        """#

    static let profileScript = #"""
        (() => {
            if (location.origin !== 'https://www.netflix.com' ||
                !/^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname)) return '';
            const shown = node => node && node.getClientRects().length && getComputedStyle(node).visibility === 'visible';
            if ([...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"]')].some(shown)) return '';
            const nav = document.querySelector('nav[data-uia="navigation"], header, .pinning-header');
            if (!shown(nav)) return '';
            // Require a profile-specific heading or a switcher that names
            // the active profile. An account menu alone can be shared by everyone.
            for (const heading of document.querySelectorAll('h2,[role="heading"]')) {
                const match = heading.textContent.trim().match(/^Continue watching for (.+)$/i);
                if (shown(heading) && match) return match[1].slice(0,100);
            }
            for (const button of nav.querySelectorAll('[data-uia*="profile"], .account-dropdown-button')) {
                if (!shown(button) || button.closest('[role="menu"],[role="menuitem"],[role="listbox"],[data-uia*="switch"]')) continue;
                const name = button.getAttribute('aria-label')?.trim() || '';
                const match = name.match(/^Current profile: (.+)$/i);
                if (match) return match[1].slice(0,100);
            }
            return '';
        })()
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
