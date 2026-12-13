#if os(iOS)
import AppIntents
import CoreGraphics
import Foundation
import SwiftUI
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// What the default presentation draws for a snapshot (SPEC §8.2, §8.6): a stale `.counting` reads as "Time's up"
/// without animation; `.ringing` pulses only while fresh.
enum CountdownDisplay: Hashable {
    case counting(start: Date, fire: Date)
    case timesUp(pulsing: Bool)
    case done
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
    case paused(remaining: Span)

    init(_ snapshot: ActivitySnapshot) {
        switch snapshot.phase {
        case .counting(let start, let fire):
            self = snapshot.isStale ? .timesUp(pulsing: false) : .counting(start: start, fire: fire)
        case .ringing:
            self = .timesUp(pulsing: !snapshot.isStale)
        case .finished:
            self = .done
        case .waiting(let next, let interval, let occurrence, let total):
            self = .waiting(next: next, interval: interval, occurrence: occurrence, total: total)
        case .paused(let remaining):
            self = .paused(remaining: remaining)
        }
    }

    /// Stop is offered until the alarm is done.
    var showsStop: Bool {
        if case .done = self { return false }
        return true
    }

    /// The live interval of a counting or waiting display; `nil` otherwise. Never a malformed range.
    var interval: ClosedRange<Date>? {
        switch self {
        case .counting(let start, let fire): return min(start, fire) ... max(start, fire)
        case .waiting(let next, let every, _, _): return next.addingTimeInterval(-max(every.seconds, 1)) ... next
        case .timesUp, .done, .paused: return nil
        }
    }
}

/// The countdown text: live on iOS 16+ (`Text(timerInterval:)`), the `.timer` date style below (§8.7); words for the
/// other displays, shorter ones in the island when `compact`.
struct CountdownText: View {
    let display: CountdownDisplay
    let compact: Bool

    var body: some View {
        switch display {
        case .counting, .waiting:
            if let interval = display.interval { LiveCountdown(interval: interval) }
        case .timesUp:
            Text(compact ? "Up!" : "Time's up")
        case .done:
            Text("Done")
        case .paused(let remaining):
            Text(Self.clock(remaining.seconds)).monospacedDigit()
        }
    }

    /// `h:mm:ss` or `m:ss`.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0).rounded())
        let (hours, minutes, rest) = (total / 3_600, total % 3_600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

struct LiveCountdown: View {
    let interval: ClosedRange<Date>

    var body: some View {
        if #available(iOS 16.0, *) {
            Text(timerInterval: interval, countsDown: true).monospacedDigit()
        } else {
            Text(interval.upperBound, style: .timer).monospacedDigit()
        }
    }
}

/// The progress of a counting or waiting display, live on 16+ and full otherwise; a full bar once the time is up, a
/// dimmed one when done or paused. `circular` is the minimal ring (§8.2).
struct TimerProgress: View {
    let display: CountdownDisplay
    let accent: Color
    let circular: Bool

    var body: some View {
        Group {
            if let interval = display.interval {
                if #available(iOS 16.0, *) {
                    ProgressView(timerInterval: interval, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                } else {
                    ProgressView(value: 1)
                }
            } else if case .timesUp = display {
                ProgressView(value: 1)
            } else {
                ProgressView(value: 1).opacity(0.4)
            }
        }
        .progressViewStyle(TimerProgressStyle(circular: circular))
        .tint(accent)
    }
}

/// `.circular` or `.linear`, chosen without erasing the view.
struct TimerProgressStyle: ProgressViewStyle {
    let circular: Bool

    func makeBody(configuration: Configuration) -> some View {
        if circular {
            CircularProgressViewStyle().makeBody(configuration: configuration)
        } else {
            LinearProgressViewStyle().makeBody(configuration: configuration)
        }
    }
}

/// Stored artwork in a rounded square (56 pt / 12 on the lock screen, smaller in the island).
struct Artwork: View {
    let image: CGImage
    let title: String
    let side: CGFloat
    let radius: CGFloat

    var body: some View {
        Image(image, scale: 1, label: Text(title))
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Stop (§8.5, §8.7): `Button(intent:)` on 17+, the deep link on 16.2 … 16.x when the host declares a scheme, nothing
/// otherwise; absent once the alarm is done. `prefersIntent` is the 17 gate; T-AVL-1 forces `false` to render the
/// 16.x link on any runtime (Appendix C-25).
struct StopControl: View {
    let snapshot: ActivitySnapshot
    let accent: Color
    let compact: Bool
    let prefersIntent: Bool

    nonisolated init(snapshot: ActivitySnapshot, accent: Color, compact: Bool, prefersIntent: Bool = Self.platformHasIntents) {
        self.snapshot = snapshot
        self.accent = accent
        self.compact = compact
        self.prefersIntent = prefersIntent
    }

    /// `true` from iOS 17 (`LiveActivityIntent`, `Button(intent:)`, F-7).
    nonisolated static var platformHasIntents: Bool {
        if #available(iOS 17.0, *) { return true }
        return false
    }

    var body: some View {
        if CountdownDisplay(snapshot).showsStop {
            if prefersIntent, #available(iOS 17.0, *) {
                Button(intent: StopAlarmIntent(alarmID: snapshot.alarmID)) { label }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
            } else if let url = snapshot.stopURL {
                Link(destination: url) { label }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
            }
        }
    }

    @ViewBuilder private var label: some View {
        if compact {
            Image(systemName: "stop.fill").accessibilityLabel(Text("Stop"))
        } else {
            Label("Stop", systemImage: "stop.fill")
        }
    }
}
#endif
