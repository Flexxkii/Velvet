import Playback
import SwiftUI
import WebKit

enum CardReadout {
    // Limit discovery to rendered watch anchors on Netflix's catalogue pages.
    // The title ID used to open a details page isn't a playable episode ID.
    private static let common = #"""
        const catalogue = () => location.origin === 'https://www.netflix.com' &&
            /^\/(browse|search|title|latest)(\/|$)/.test(location.pathname);
        const shown = node => {
            const rect = node?.getBoundingClientRect();
            if (!rect || rect.width <= 0 || rect.height <= 0 || rect.right <= 0 || rect.bottom <= 0 ||
                rect.left >= innerWidth || rect.top >= innerHeight || getComputedStyle(node).visibility !== 'visible') return false;
            for (let n = node; n; n = n.parentElement)
                if (n.hidden || n.inert || n.getAttribute('aria-hidden') === 'true' || getComputedStyle(n).opacity === '0') return false;
            return true;
        };
        const cardFor = node => node.closest('.title-card,.slider-item,.previewModal--container,.billboard,[data-uia="title-card"],[data-uia="previewModal--container"]');
        const playable = link => link?.matches('a[href]') && link.origin === location.origin && !link.username &&
            !link.password && /^\/watch\/\d{1,16}$/.test(link.pathname) && shown(link);
        const entry = link => {
            const container = cardFor(link) || link;
            const image = [...container.querySelectorAll('img')].find(shown);
            const label = [image?.alt, container.querySelector('.fallback-text,h2,h3')?.innerText,
                container.getAttribute('aria-label'),link.getAttribute('aria-label'),link.innerText]
                .map(s => s?.trim().replace(/\s+/g,' ')).find(s => s && !/^(?:play|resume|watch|more info)$/i.test(s));
            const name = label?.slice(0,180) || 'Netflix · ' + link.pathname.split('/').pop();
            const art = image?.currentSrc || image?.src || '';
            return {path:link.pathname,name,artwork:/^https:\/\/[\w.-]+\.nflx(?:img\.(?:net|com)|so\.net|ext\.com)\//i.test(art)
                ? art.split(/[?#]/)[0].slice(0,1200) : ''};
        };
        """#

    static let visible = #"""
        \#(common)
        if (!catalogue()) return [];
        const seen = new Set();
        return [...document.querySelectorAll('a[href*="/watch/"]')].filter(a => {
            if (!playable(a) || seen.has(a.pathname)) return false;
            seen.add(a.pathname);
            return true;
        }).slice(0,40).map(entry);
        """#

    static let listener = #"""
        ;(() => {
            \#(common)
            window.addEventListener('contextmenu', event => {
                if (!event.isTrusted || !catalogue() || !event.target.closest) return;
                const direct = event.target.closest('a[href]');
                const options = playable(direct) ? [direct] :
                    [...(cardFor(event.target)?.querySelectorAll('a[href*="/watch/"]') || [])].filter(playable);
                if (options.length !== 1) return;
                event.preventDefault();
                window.webkit.messageHandlers.queueCard.postMessage(entry(options[0]));
            },true);
        })();
        """#

    static func title(_ values: [String: String]) -> SavedTitle? {
        guard let path = values["path"], let name = values["name"] else { return nil }
        let title = SavedTitle(path: path, name: name, artwork: RecentTitle.imageURL(values["artwork"]))
        return title.valid ? title : nil
    }
}

@MainActor
final class QuickAddHandler: NSObject, WKScriptMessageHandler {
    weak var browser: Browser?
    weak var history: WatchHistory?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let browser, !browser.accessLocked, let history, message.webView === browser.webView, message.frameInfo.isMainFrame,
              let page = browser.url, page.host == "www.netflix.com", NetflixURL.allows(page),
              !browser.loading, browser.library == nil, !browser.isPlayer, browser.sheet == nil,
              let data = message.body as? [String: String], let item = CardReadout.title(data) else { return }
        guard let key = history.profileKey else { browser.showNotice("Open Browse Netflix to confirm your profile."); return }
        let menu = NSMenu()
        menu.addItem(withTitle: item.name, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        for (i, label) in ["Play Next", "Play Last", "Play Now"].enumerated() {
            let action = menu.addItem(withTitle: label, action: #selector(selected(_:)), keyEquivalent: "")
            action.target = self
            action.tag = i
            action.representedObject = Selection(item: item, key: key, document: browser.document)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private struct Selection {
        let item: SavedTitle
        let key: String
        let document: Int
    }

    @objc private func selected(_ sender: NSMenuItem) {
        guard let browser, !browser.accessLocked, let history, let selection = sender.representedObject as? Selection,
              history.profileKey == selection.key, browser.document == selection.document,
              !browser.loading, !browser.isPlayer else { return }
        if sender.tag == 2 { history.play(selection.item, in: browser); return }
        history.enqueue(selection.item, at: sender.tag == 0 ? .next : .last)
        browser.showNotice("Up Next · \(selection.item.name)")
    }
}

struct QuickAddSheet: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @State private var items: [SavedTitle]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Add to Up Next").font(.title2.bold())
                Spacer()
                Button("Add Link…") { browser.presentAfterDismissal(.addQueue) }.disabled(!history.recognized)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(18)
            Divider()
            Group {
                if !history.recognized {
                    ContentUnavailableView("Choose a profile", systemImage: "person.crop.circle",
                                           description: Text("Open Browse Netflix to identify your profile."))
                } else if let items, !items.isEmpty {
                    List(items) { item in
                        HStack(spacing: 12) {
                            TitleArt(url: item.artwork).frame(width: 92, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(item.name).font(.headline).lineLimit(2)
                            Spacer()
                            if history.personal.queue.contains(where: { $0.id == item.id }) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Queued")
                            }
                            Menu("Queue") { QueueActions(history: history, item: item) }.fixedSize()
                        }.padding(.vertical, 4)
                    }.listStyle(.inset)
                } else if items != nil {
                    ContentUnavailableView("No playable links in view", systemImage: "play.rectangle",
                        description: Text("Try a title’s preview or right-click a visible Play link. You can also paste a Netflix watch link."))
                } else { ProgressView("Checking visible titles…") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(width: 530, height: 390)
        .onChange(of: history.profileKey) { dismiss() }
        .task(id: browser.url) {
            let values = try? await browser.webView.callAsyncJavaScript(CardReadout.visible, arguments: [:],
                                                                       in: nil, contentWorld: .defaultClient) as? [[String: String]]
            if !Task.isCancelled { items = (values ?? []).compactMap(CardReadout.title) }
        }
    }
}
