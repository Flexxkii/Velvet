import AppKit
import SwiftUI

enum ShelfSize: String, CaseIterable {
    case compact = "Compact", standard = "Standard", large = "Large"
    var width: CGFloat {
        switch self {
        case .compact: 166
        case .standard: 214
        case .large: 274
        }
    }
    var height: CGFloat { (width * 9 / 16).rounded() }
}

/// Session-only state. Never persist catalogue contents, artwork or scroll positions.
@MainActor
final class HomeState {
    private(set) var profile: String?
    private var catalogue: [DiscoverRow] = []
    private var offsets: [String: CGPoint] = [:]
    private var previews: [String: PreviewInfo] = [:]

    func discardPreviews() {
        previews.removeAll()
    }

    func reset() {
        profile = nil
        catalogue = []
        offsets = [:]
        previews = [:]
    }

    func bind(_ profile: String) {
        if self.profile != profile { reset(); self.profile = profile }
    }

    func store(_ rows: [DiscoverRow], profile: String) {
        bind(profile)
        catalogue = Array(rows.prefix(24))
    }

    func rows(for owner: String?) -> [DiscoverRow] {
        owner != nil && owner == profile ? catalogue : []
    }

    func storePreview(_ info: PreviewInfo, request: PreviewRequest) {
        bind(request.profile)
        if previews.count >= 10, let first = previews.keys.first { previews[first] = nil }
        previews[request.item.id] = info
    }

    func preview(_ request: PreviewRequest) -> PreviewInfo? {
        request.profile == profile ? previews[request.item.id] : nil
    }

    func offset(_ row: String, owner: String?) -> CGPoint? {
        owner != nil && profile == owner ? offsets[row] : nil
    }

    func save(_ point: CGPoint, row: String, owner: String?) {
        guard let owner, owner == profile, point.x.isFinite, point.y.isFinite else { return }
        if offsets.count >= 64 && offsets[row] == nil { offsets = [:] }
        offsets[row] = CGPoint(x: max(point.x, 0), y: max(point.y, 0))
    }
}

/// Keep reading positions off the SwiftUI update path during live scrolling.
struct ShelfAnchor: NSViewRepresentable {
    let store: HomeState
    let row: String
    let profile: String?
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {
        view.connect(store: store, row: row, profile: profile)
    }

    final class Marker: NSView {
        private weak var store: HomeState?
        private weak var clip: NSClipView?
        private var row = ""
        private var profile: String?
        private var restored = false
        private var settling = false
        private var generation = 0

        func connect(store: HomeState, row: String, profile: String?) {
            if self.profile != profile || self.row != row { restored = false; generation += 1 }
            self.store = store
            self.row = row
            self.profile = profile
            attach()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        private func attach() {
            let newClip = window == nil ? nil : enclosingScrollView?.contentView
            if clip !== newClip {
                NotificationCenter.default.removeObserver(self)
                generation += 1
                clip = newClip
                restored = false
                settling = false
                if let clip {
                    clip.postsBoundsChangedNotifications = true
                    NotificationCenter.default.addObserver(self, selector: #selector(save),
                        name: NSView.boundsDidChangeNotification, object: clip)
                    NotificationCenter.default.addObserver(self, selector: #selector(startScrolling),
                        name: NSScrollView.willStartLiveScrollNotification, object: enclosingScrollView)
                }
            }
            guard clip != nil, !restored else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.restored, self.clip != nil else { return }
                self.restored = true
                guard let point = self.store?.offset(self.row, owner: self.profile), point != .zero else { return }
                self.settling = true
                self.restore(point)
                // The toolbar and split view can finish restoring their insets
                // after the first layout pass. A viewer scroll always wins.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, generation = self.generation] in
                    guard let self, self.settling, self.generation == generation else { return }
                    self.restore(point)
                    self.settling = false
                }
            }
        }

        private func restore(_ point: CGPoint) {
            guard let clip, let scroll = enclosingScrollView, clip.documentView != nil else { return }
            let rect = clip.constrainBoundsRect(NSRect(origin: point, size: clip.bounds.size))
            clip.scroll(to: rect.origin)
            scroll.reflectScrolledClipView(clip)
        }

        @objc private func startScrolling() { settling = false }

        @objc private func save() {
            guard restored, let clip, window != nil else { return }
            if let event = NSApp.currentEvent, [.scrollWheel, .leftMouseDragged].contains(event.type) {
                settling = false
            }
            guard !settling else { return }
            store?.save(clip.bounds.origin, row: row, owner: profile)
        }
    }
}
