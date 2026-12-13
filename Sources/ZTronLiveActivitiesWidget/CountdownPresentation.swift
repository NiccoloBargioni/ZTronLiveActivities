#if os(iOS)
import Foundation
import SwiftUI
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// The default presentation (SPEC §8.2), the "Apple Music" layout: artwork, title and subtitle, a live countdown with
/// its progress, and Stop. The lock-screen views live in `CountdownLockScreen.swift`, the Dynamic Island regions in
/// `CountdownIsland.swift`, the pieces both share in `CountdownParts.swift` (Appendix C-13).
public struct CountdownPresentation: ActivityPresentation {
    private(set) var accent: Color = .orange
    private(set) var showsArtwork = true
    private(set) var showsSubtitle = true

    public init() {}

    /// The tint of the countdown, progress, Stop and keyline; default `.orange`.
    public func accented(_ color: Color) -> CountdownPresentation { with { $0.accent = color } }

    public func hidingArtwork() -> CountdownPresentation { with { $0.showsArtwork = false } }

    public func hidingSubtitle() -> CountdownPresentation { with { $0.showsSubtitle = false } }

    public var keylineTint: Color? { accent }

    public func lockScreen(_ snapshot: ActivitySnapshot) -> some View {
        CountdownLockScreen(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork, showsSubtitle: showsSubtitle)
    }

    public func expandedLeading(_ snapshot: ActivitySnapshot) -> some View {
        CountdownExpandedLeading(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork)
    }

    public func expandedTrailing(_ snapshot: ActivitySnapshot) -> some View {
        StopControl(snapshot: snapshot, accent: accent, compact: true)
    }

    public func expandedCenter(_ snapshot: ActivitySnapshot) -> some View {
        CountdownExpandedCenter(snapshot: snapshot, accent: accent)
    }

    public func expandedBottom(_ snapshot: ActivitySnapshot) -> some View {
        TimerProgress(display: CountdownDisplay(snapshot), accent: accent, circular: false)
    }

    public func compactLeading(_ snapshot: ActivitySnapshot) -> some View {
        CountdownCompactLeading(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork)
    }

    public func compactTrailing(_ snapshot: ActivitySnapshot) -> some View {
        CountdownText(display: CountdownDisplay(snapshot), compact: true)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
    }

    public func minimal(_ snapshot: ActivitySnapshot) -> some View {
        CountdownMinimal(snapshot: snapshot, accent: accent)
    }

    // MARK: Accessibility (§8.2, R-27)

    /// "Timer <title>, <remaining> remaining" while the alarm counts, waits or is paused; "Timer <title> finished" once
    /// it rings, is stale or is done. The remaining span is the system's own relative wording, as of `now`.
    package static func accessibilityLabel(for snapshot: ActivitySnapshot, now: Date) -> String {
        let name = snapshot.title.isEmpty ? "Timer" : "Timer \(snapshot.title)"
        switch CountdownDisplay(snapshot) {
        case .counting(_, let fire):
            return "\(name), \(remaining(fire.timeIntervalSince(now))) remaining"
        case .waiting(let next, _, _, _):
            return "\(name), \(remaining(next.timeIntervalSince(now))) remaining"
        case .paused(let span):
            return "\(name), \(remaining(span.seconds)) remaining"
        case .timesUp, .done:
            return "\(name) finished"
        }
    }

    /// `seconds` in the system's full relative units, two at most ("4 minutes, 59 seconds").
    static func remaining(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        let text = formatter.string(from: max(seconds.rounded(), 0)) ?? ""
        return text.isEmpty ? "0 seconds" : text
    }

    private func with(_ change: (inout CountdownPresentation) -> Void) -> CountdownPresentation {
        var copy = self
        change(&copy)
        return copy
    }
}
#endif
