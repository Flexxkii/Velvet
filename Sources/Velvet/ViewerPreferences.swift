import CryptoKit
import Foundation
import WebKit

/// Existing player services and @AppStorage controls share a single set of live
/// keys. Swap just the viewer's preferences at a verified profile boundary.
/// Leave layout, authentication, connectivity and device safety controls alone.
struct ViewerPreferences {
    private static let individual: Set<String> = [
        "homeOrder", "homeHidden", "hideCompleted", "shelfSize", "stackShelves", "hideSpoilers",
        "skipForward", "skipBackward", "replayInterval", "skipIntros", "skipRecaps", "advanceEpisodes",
        "playQueue", "showFinishTime", "immersivePlayback", "immersiveDelay", "showPlaybackHUD",
        "subtitlesWhenMuted", "customCaptionStyle", "captionSize", "captionColor", "captionBackdrop"
    ]
    private static let owner = "viewerSettings.active.v1"
    private static let snapshot = "viewerSettings.saved.v1."
    private static let common = snapshot + "base"
    private static let duplicates = "viewerSettings.duplicates.v1"
    private static let avatars = "viewerSettings.firstAvatars.v1"

    let defaults: UserDefaults

    private func contents() -> [String: Any] {
        defaults.dictionaryRepresentation().filter { Self.individual.contains($0.key) || $0.key.hasPrefix("cinema") }
    }

    func activate(_ profile: String?) {
        let previous = defaults.string(forKey: Self.owner)
        guard previous != profile else { return }
        let current = contents()
        defaults.set(current, forKey: previous.map { Self.snapshot + $0 } ?? Self.common)
        let baseline = defaults.dictionary(forKey: Self.common) ?? [:]
        let next = profile.flatMap { defaults.dictionary(forKey: Self.snapshot + $0) } ?? baseline
        for key in current.keys where next[key] == nil { defaults.removeObject(forKey: key) }
        for (key, value) in next where Self.individual.contains(key) || key.hasPrefix("cinema") {
            if let old = current[key] as? NSObject, old.isEqual(value) { continue }
            defaults.set(value, forKey: key)
        }
        defaults.set(profile, forKey: Self.owner)
    }

    func erase() {
        activate(nil)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.snapshot) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Self.duplicates)
        defaults.removeObject(forKey: Self.avatars)
    }

    static func digest(_ name: String) -> String {
        rawDigest(name.precomposedStringWithCanonicalMapping)
    }

    private static func rawDigest(_ name: String) -> String {
        Data(SHA256.hash(data: Data(name.utf8))).base64EncodedString()
    }

    private static func candidateKeys(_ name: String) -> Set<String> {
        [digest(name), rawDigest(name), rawDigest(name.decomposedStringWithCanonicalMapping)]
    }

    // Missing registries are normal on a fresh install. An unreadable one may
    // contain the only indication that a visible name belongs to two people.
    private func registry(_ key: String) -> [String: Any]? {
        guard let value = defaults.object(forKey: key) else { return [:] }
        return value as? [String: Any]
    }

    private static func validAvatar(_ value: Any) -> Bool {
        guard let text = value as? String else { return false }
        return Data(base64Encoded: text)?.count == SHA256.Digest.byteCount
    }

    private static func validDuplicates(_ value: Any) -> Bool {
        guard let ids = value as? [String] else { return false }
        // An empty list means the picker could not distinguish the avatars.
        return ids.isEmpty || (ids.count > 1 && Set(ids).count == ids.count && ids.allSatisfy(validAvatar))
    }

    var identityRecoveryMessage: String? {
        guard let known = registry(Self.duplicates), let first = registry(Self.avatars),
              known.values.allSatisfy(Self.validDuplicates), first.values.allSatisfy(Self.validAvatar) else {
            return "Velvet couldn’t read some profile identities. Affected libraries stay hidden. Erase All Local Viewer Data resets identities and removes all profiles’ local libraries and settings on this Mac."
        }
        return nil
    }

    /// Older releases hashed the bytes exactly as displayed. Keep using a
    /// single existing key across all stores, including languages and backups.
    /// Two independent libraries must never be combined by spelling alone.
    func storageKey(for identity: String) -> String? {
        let keys = Self.candidateKeys(identity)
        guard keys.count > 1 else { return keys.first }
        let preferences = defaults.dictionaryRepresentation()
        var existing = keys.filter { key in
            preferences[Self.snapshot + key] != nil || preferences[Self.owner] as? String == key ||
            preferences.keys.contains {
                ($0.hasPrefix("audioLanguage.") || $0.hasPrefix("subtitleLanguage.")) &&
                ($0.hasSuffix("." + key) || $0.hasPrefix("audioLanguage.series." + key + "."))
            }
        }
        for store in ["recentTitles.v1", "recentTitles.v2", "recentSearches.v1", "sceneBookmarks.v1",
                      "personalLibrary.v1", "libraryBackups.v1", "profilePrivacy.v1"] {
            guard let data = preferences[store] as? Data,
                  let records = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            existing.formUnion(keys.filter { records[$0] != nil })
        }
        guard existing.count < 2 else { return nil }
        return existing.first ?? Self.digest(identity)
    }

    // Only split an existing display name when Netflix has actually shown
    // two profiles by that name. An ambiguous avatar never selects a library.
    func observePicker(_ choices: [[String: String]]) {
        guard !choices.isEmpty, var known = registry(Self.duplicates) else { return }
        let groups = Dictionary(grouping: choices, by: { ($0["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) })
        var changed = false
        for (name, profiles) in groups where !name.isEmpty && profiles.count > 1 {
            let avatars = profiles.compactMap { Self.avatarKey($0["avatar"]) }
            let keys = Set(profiles.flatMap { Self.candidateKeys(($0["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) })
            guard keys.compactMap({ known[$0] }).allSatisfy(Self.validDuplicates) else { continue }
            for key in keys { known.removeValue(forKey: key) }
            known[Self.digest(name)] = avatars.count == profiles.count && Set(avatars).count == profiles.count ? avatars : []
            changed = true
        }
        if changed { defaults.set(known, forKey: Self.duplicates) }
    }

    private static func avatarKey(_ value: String?) -> String? {
        guard let url = RecentTitle.imageURL(value) else { return nil }
        return rawDigest(url.path)
    }

    func identity(_ label: String, avatar: String?) -> String? {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("\u{0}") else { return nil }
        let user = Self.digest(name)
        let candidates = Self.candidateKeys(name)
        guard var first = registry(Self.avatars), var known = registry(Self.duplicates),
              candidates.compactMap({ first[$0] }).allSatisfy(Self.validAvatar) else { return nil }
        let originals = Set(candidates.compactMap { first[$0] as? String })
        let current = Self.avatarKey(avatar)
        let options = candidates.compactMap { known[$0] }
        if !options.isEmpty {
            guard let current, options.allSatisfy(Self.validDuplicates),
                  options.allSatisfy({ ($0 as? [String])?.contains(current) == true }) else { return nil }
            return originals.count == 1 && originals.contains(current) ? name : name + "\u{0}" + current
        }
        guard originals.count <= 1 else { return nil }
        // A switch can complete before the next menu observation. Never hand
        // a known profile's data to a second avatar with the same label.
        if let current {
            if let original = originals.first, original != current {
                known[user] = [original, current]
                defaults.set(known, forKey: Self.duplicates)
                return name + "\u{0}" + current
            }
            if originals.isEmpty {
                first[user] = current
                defaults.set(first, forKey: Self.avatars)
            }
        }
        return name
    }

}

extension WatchHistory {
    // Explicit, visible labels have to agree. A generic avatar can confirm a
    // prior match on Search, but must never override conflicting evidence.
    private static let profileReader = #"""
        previous => {
            if (location.origin !== 'https://www.netflix.com' ||
                !/^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname)) return {};
            const shown = el => el && el.getClientRects().length && getComputedStyle(el).visibility === 'visible';
            const clean = text => (text || '').trim().normalize('NFC');
            const gate = [...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"],[data-uia="profile-gate-container"]')].find(shown);
            if (gate) return {};
            const nav = document.querySelector('nav[data-uia="navigation"], header, .pinning-header');
            if (!shown(nav)) return {};
            const names = new Set();
            for (const heading of document.querySelectorAll('h2,[role="heading"]')) {
                const match = heading.textContent.trim().match(/^Continue watching for (.+)$/i);
                if (shown(heading) && match) names.add(clean(match[1]));
            }
            const buttons = [...nav.querySelectorAll('button[aria-haspopup],[role=button][aria-haspopup],[data-uia*="profile"],.account-dropdown-button,[aria-label^="Current profile:" i]')]
                .filter(el => shown(el) && !el.closest('[role=menuitem],[role=menu],[role=listbox],[data-uia*="switch"]'));
            const known = clean(previous);
            let confirmations = 0;
            for (const button of buttons) {
                const explicit = clean(button.getAttribute('aria-label'));
                const ids = (button.getAttribute('aria-labelledby') || '').split(/\s+/);
                const labelled = clean(ids.map(id => document.getElementById(id)?.textContent || '').join(' '));
                const match = (explicit || labelled).match(/^Current profile: (.+)$/i);
                if (match) names.add(clean(match[1]));
                if (!known || !(button.querySelector('img') || button.matches('[data-uia*="profile"], .account-dropdown-button'))) continue;
                const labels = explicit ? [explicit] : [labelled, clean(button.querySelector('img')?.alt), clean(button.textContent)];
                if (labels.includes(known)) confirmations++;
            }
            if (names.size > 1 || (confirmations && names.size && !names.has(known))) return {conflict: true};
            const active = names.values().next().value || (confirmations === 1 ? known : '');
            if (!active || active.length > 100) return {};
            return {active};
        }
        """#

    static let profileScript = "((\(profileReader))('').active || '')"
    static let matchesProfile = "return !!name && (\(profileReader))(name).active === name.trim().normalize('NFC');"

    static let profileEvidence = #"""
        return (() => {
            if (location.origin !== 'https://www.netflix.com') return {};
            const shown = el => el && el.getClientRects().length && getComputedStyle(el).visibility === 'visible';
            const image = el => {
                if (!el) return '';
                const icon = el.querySelector('img,.profile-icon');
                if (!icon) return '';
                const source = icon.currentSrc || icon.src || getComputedStyle(icon).backgroundImage.match(/^url\(["']?(https:[^"')]+)/)?.[1];
                if (!source) return '';
                try {
                    const url = new URL(source, location.href);
                    return url.origin + url.pathname;
                } catch { return ''; }
            };
            const gate = [...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"],[data-uia="profile-gate-container"]')].find(shown);
            if (gate) {
                const choices = [...gate.querySelectorAll('.profile-name,[data-uia="profile-name"]')].filter(shown)
                    .slice(0,12).map(node => ({name: node.textContent.trim().slice(0,100), avatar: image(node.closest('li,.profile,a'))}));
                return {choices};
            }
            const nav = document.querySelector('nav[data-uia="navigation"], header, .pinning-header');
            const result = (\#(profileReader))(name);
            if (result.conflict) return result;
            const active = result.active;
            if (!nav || !active) return {};
            const trigger = [...nav.querySelectorAll('button[aria-haspopup],[role=button][aria-haspopup],.account-dropdown-button')]
                .filter(el => shown(el) && !el.closest('[role=menuitem],[role=menu],[data-uia*="switch"]') && el.querySelector('img'));
            const others = [...document.querySelectorAll('[role=menuitem],[data-uia*="profile-switch"],.sub-menu-item.profile')]
                .filter(el => shown(el) && el.querySelector('img') && !el.parentElement.closest('[role=menuitem],[data-uia*="profile-switch"],.sub-menu-item.profile'))
                .slice(0,12).map(node => ({name: (node.innerText || node.querySelector('img').alt || '').trim().slice(0,100), avatar: image(node)}));
            return {active, others, avatar: trigger.length === 1 ? image(trigger[0]) : ''};
        })()
        """#
}

extension Browser {
    /// Reveal Netflix's own picker. Never select a profile or fill in a PIN.
    func showProfiles() {
        guard !accessLocked, sheet == nil, fullscreenState == .notInFullscreen else { return }
        closeLibrary()
        if isPlayer || url?.path.hasPrefix("/browse") != true { open(.home) }
        Task { [weak self] in
            for _ in 0..<32 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !self.accessLocked, self.library == nil, self.sheet == nil else { return }
                if self.loading || self.isPlayer { continue }
                guard self.url?.path.hasPrefix("/browse") == true else { return }
                let opened = try? await self.webView.callAsyncJavaScript(#"""
                    if (location.origin !== 'https://www.netflix.com' || !location.pathname.startsWith('/browse')) return false;
                    const shown = el => el && el.getClientRects().length && getComputedStyle(el).visibility === 'visible';
                    if ([...document.querySelectorAll('.profiles-gate-container,[data-uia="profiles-gate"]')].some(shown)) return true;
                    const nav = document.querySelector('nav[data-uia="navigation"],header,.pinning-header');
                    if (!shown(nav)) return false;
                    const buttons = [...nav.querySelectorAll('button[aria-haspopup],[role=button][aria-haspopup],.account-dropdown-button')]
                        .filter(b => shown(b) && b.querySelector('img') && !b.closest('[role=menu],[role=menuitem],a[href]'));
                    if (buttons.length !== 1) return false;
                    const button = buttons[0];
                    button.focus();
                    if (button.getAttribute('aria-expanded') !== 'true') {
                        button.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
                        if (button.getAttribute('aria-expanded') !== 'true') button.click();
                    }
                    return true;
                    """#, arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool
                if opened == true { return }
            }
            if self?.accessLocked == false { self?.showNotice("Choose a profile from Netflix’s account menu.") }
        }
    }
}
