import SwiftUI

struct QueueEstimate: Equatable {
    let seconds: Double
    let unknown: Int

    init(queue: [SavedTitle], titles: [RecentTitle]) {
        let recent = Dictionary(titles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var total = 0.0, missing = 0
        for item in queue {
            if let progress = recent[item.id] {
                total += progress.point.duration - (progress.completed == true ? 0 : progress.point.position)
            } else if let duration = item.duration, item.valid { total += duration }
            else { missing += 1 }
        }
        seconds = total
        unknown = missing
    }
}

struct QueueSummary: View {
    @ObservedObject var history: WatchHistory
    let allowUndoShortcut: Bool

    var body: some View {
        let queue = history.personal.queue
        let estimate = QueueEstimate(queue: queue, titles: history.titles)
        if !queue.isEmpty || history.removedFromQueue != nil {
            HStack(spacing: 10) {
                if let removed = history.removedFromQueue {
                    Text("Removed \(removed.name)").lineLimit(1)
                    Button("Undo", action: history.undoRemoval)
                        .keyboardShortcut(allowUndoShortcut ? KeyboardShortcut("z") : nil)
                        .accessibilityLabel("Undo queue removal")
                } else {
                    if estimate.seconds > 0 {
                        let time = Duration.seconds(estimate.seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                        TimelineView(.everyMinute) { context in
                            let finish = context.date.addingTimeInterval(estimate.seconds)
                            if estimate.unknown == 0 {
                                Label("\(time) · Finish around \(finish.formatted(date: .omitted, time: .shortened))", systemImage: "clock")
                            } else {
                                Label("At least \(time) · \(estimate.unknown) unknown", systemImage: "clock")
                            }
                        }
                    } else { Label("Running times unavailable", systemImage: "clock") }
                }
                Spacer()
                Text(queue.count == 1 ? "1 title" : "\(queue.count) titles")
            }.font(.callout).foregroundStyle(.secondary).padding(.bottom, 12)
        }
    }
}

struct QueueActions: View {
    @ObservedObject var history: WatchHistory
    let item: SavedTitle

    var body: some View {
        let queued = history.personal.queue.contains { $0.id == item.id }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            history.enqueue(item, at: .next)
        }.disabled(history.personal.queue.first?.id == item.id)
        Button("Play Last", systemImage: "text.append") {
            history.enqueue(item, at: .last)
        }.disabled(history.personal.queue.last?.id == item.id)
        if queued {
            Button("Remove from Up Next", systemImage: "minus.circle") { history.toggle(item, in: .queue) }
        }
    }
}
