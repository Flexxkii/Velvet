import CryptoKit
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

struct RecentTitle: Equatable, Codable {
    let name: String
    let point: ResumePoint
    var url: URL { Catalogue.home.url.deletingLastPathComponent().appending(path: point.path) }
    var remaining: String { "\(max(1, Int(ceil((point.duration - point.position) / 60)))) min left" }
}

/// The catalogue exposes the current profile through the accessible account
/// menu. Never read sign-in fields, cookies, hidden account IDs or page state.
@MainActor
final class WatchHistory: ObservableObject {
    @Published private(set) var recent: RecentTitle?
    @Published private(set) var recognized = false
    private var profileKey: String?
    private var lastCatalogue: Int?
    private var verifiedName: String?
    private var launchPending = true
    private let defaults: UserDefaults
    private static let key = "recentTitles.v1"
    private var lastSave: RecentTitle?
    private var ignorePath: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var records: [String: RecentTitle] {
        get {
            guard let data = defaults.data(forKey: Self.key),
                  let result = try? JSONDecoder().decode([String: RecentTitle].self, from: data) else { return [:] }
            return result
        }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.key) }
            else { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
        }
    }

    func select(profile: String?) {
        let name = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = name.isEmpty ? nil : Data(SHA256.hash(data: Data(name.utf8))).base64EncodedString()
        guard key != profileKey else { return }
        profileKey = key
        recognized = key != nil
        lastSave = nil
        recent = nil
        if let key, let value = records[key],
           ResumePoint(path: value.point.path, position: value.point.position, duration: value.point.duration) != nil {
            recent = value
        }
    }

    func clear(whileWatching path: String? = nil) {
        records = [:]
        recent = nil
        ignorePath = path
        lastSave = nil
        launchPending = false
    }

    func record(path: String, title: String?, sample: Reading) {
        guard let profileKey, ignorePath != path else { return }
        if sample.state == "Ended", recent?.point.path == path {
            recent = nil
            lastSave = nil
            records[profileKey] = nil
            return
        }
        guard sample.playingVideo || (sample.state == "Paused" && recent?.point.path == path),
              let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
              point.position >= 1, let title, !title.isEmpty else { return }
        let item = RecentTitle(name: String(title.prefix(180)), point: point)
        let changed = recent?.point.path != path || recent?.name != item.name
        guard recent != item else { return }
        recent = item
        if changed || sample.state == "Paused" || abs(point.position - (lastSave?.point.position ?? -10)) >= 5 {
            save()
        }
    }

    func save() {
        guard let profileKey, let recent, recent != lastSave else { return }
        records[profileKey] = recent
        lastSave = recent
    }

    struct Page: Equatable {
        let url: URL?
        let document: Int
        let loading: Bool
        let enabled: Bool
    }

    func identify(_ page: Page, in browser: Browser, mayResume: @MainActor () -> Bool) async {
        guard page.enabled else {
            if defaults.object(forKey: Self.key) != nil { clear() }
            select(profile: nil)
            launchPending = false
            return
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
            if url.path.lowercased().contains("/logout") { clear() }
            return
        }
        if lastCatalogue != page.document {
            lastCatalogue = page.document
            select(profile: nil)
        }
        if url.path != "/browse" { launchPending = false }
        guard !page.loading else { return }
        let deadline = ContinuousClock.now + .seconds(10)
        while !Task.isCancelled {
            let profile = try? await browser.webView.evaluateJavaScript(
                Self.profileScript, in: nil, contentWorld: .defaultClient) as? String
            guard !Task.isCancelled, browser.document == page.document, browser.url == url else { return }
            if let profile, !profile.isEmpty {
                verifiedName = profile
                select(profile: profile)
            } else if let verifiedName {
                // Some catalogue sections only show the profile menu. A label
                // is usable here only if Home already confirmed its exact name.
                let matches = try? await browser.webView.callAsyncJavaScript(
                    Self.matchesProfile, arguments: ["name": verifiedName],
                    in: nil, contentWorld: .defaultClient) as? Bool
                guard !Task.isCancelled, browser.document == page.document, browser.url == url else { return }
                select(profile: matches == true ? verifiedName : nil)
            } else {
                select(profile: nil)
            }
            if launchPending, recognized || ContinuousClock.now >= deadline {
                launchPending = false
                if let recent, defaults.bool(forKey: "resumeAtLaunch"), mayResume() {
                    browser.resume(recent)
                    return
                }
            }
            // Profile pickers can change within the same catalogue URL.
            do { try await Task.sleep(for: recognized ? .seconds(4) : .seconds(1)) }
            catch { return }
        }
    }

    static let matchesProfile = #"""
        if (location.origin !== 'https://www.netflix.com' ||
            !/^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname)) return false;
        const shown = node => node && node.getClientRects().length && getComputedStyle(node).visibility === 'visible';
        if ([...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"]')].some(shown)) return false;
        const nav = document.querySelector('nav[data-uia="navigation"], header, .pinning-header');
        if (!shown(nav)) return false;
        const trigger = [...nav.querySelectorAll('[aria-haspopup], .account-dropdown-button')]
            .filter(button => shown(button) && !button.closest('[role="menu"],[role="menuitem"],[role="listbox"],[data-uia*="switch"]'))
            .filter(button => button.querySelector('img') || button.matches('[data-uia*="profile"], .account-dropdown-button'));
        return trigger.length === 1 && trigger[0].getAttribute('aria-label')?.trim() === name;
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
