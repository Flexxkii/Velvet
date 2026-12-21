import SwiftUI

extension Reading {
    func estimatedFinish(at now: Date) -> Date? {
        guard playingVideo, let duration, let position, let rate, position < duration else { return nil }
        let remaining = (duration - position) / rate
        guard remaining.isFinite, remaining < Date.distantFuture.timeIntervalSince(now) else { return nil }
        return now.addingTimeInterval(remaining)
    }

    // A poll can include normal playback as well as a jump. Report the
    // measured destination, never a guess at which command was used.
    func seekDestination(from previous: Reading, elapsed: TimeInterval) -> TimeInterval? {
        guard let position, let prior = previous.position, let duration, let priorDuration = previous.duration,
              position <= duration, duration < Double(Int.max), abs(duration - priorDuration) < 2,
              state != "Ended", elapsed >= 0 else { return nil }
        let progress = previous.playingVideo ? elapsed * (previous.rate ?? 1) : 0
        guard position < prior - 3 || position > prior + progress + 3 else { return nil }
        return position
    }
}

/// This view only displays sampled state. All input stays with the player.
struct CinemaOverlay: View {
    let reading: Reading
    let volumePercent: Int?
    let showFinishTime: Bool
    let showPlaybackHUD: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feedback: String?
    @State private var lastSample = Date.now

    var body: some View {
        ZStack {
            if showFinishTime && reading.position != nil && reading.state != "Ended" {
                TimelineView(.everyMinute) { _ in
                    let now = Date.now
                    HStack(spacing: 10) {
                        Text(now, style: .time)
                        if let finish = reading.estimatedFinish(at: now) {
                            Divider().frame(height: 12)
                            Text("Ends \(finish, style: .time)")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                }
                .padding(.trailing, 20).padding(.top, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if showPlaybackHUD, let feedback {
                Text(feedback)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.opacity)
            }
        }
        .monospacedDigit()
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: feedback)
        .onChange(of: reading) { previous, current in
            let now = Date.now
            defer { lastSample = now }
            guard showPlaybackHUD,
                  let target = current.seekDestination(from: previous, elapsed: now.timeIntervalSince(lastSample))
            else { return }
            let style: Duration.TimeFormatStyle.Pattern = target >= 3600 ? .hourMinuteSecond : .minuteSecond
            feedback = "Seek to " + Duration.seconds(target.rounded(.down)).formatted(.time(pattern: style))
        }
        .onChange(of: volumePercent) { old, new in
            guard showPlaybackHUD, old != nil, let new, (0...100).contains(new) else { return }
            feedback = new == 0 ? "Volume off" : "Volume \(new)%"
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            feedback = nil
        }
    }
}
