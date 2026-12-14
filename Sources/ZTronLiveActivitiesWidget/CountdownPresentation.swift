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

    /// The default configuration: `.orange` accent, artwork and subtitle shown.
    public init() {}

    /// The tint of the countdown, progress, Stop and keyline; default `.orange`.
    public func accented(_ color: Color) -> CountdownPresentation { with { $0.accent = color } }

    /// A copy without artwork: the lock screen drops the tile, the island's leading regions show the `timer` symbol.
    public func hidingArtwork() -> CountdownPresentation { with { $0.showsArtwork = false } }

    /// A copy whose lock screen omits the subtitle; the island never shows one.
    public func hidingSubtitle() -> CountdownPresentation { with { $0.showsSubtitle = false } }

    /// The accent, `.orange` unless `accented(_:)` changed it.
    public var keylineTint: Color? { accent }

    /// Artwork (56 pt, radius 12) · title and subtitle over the phase line · Stop (§8.2). The phase line is the live
    /// countdown with its progress, "Time's up" on the accent (pulsing while fresh), a dimmed "Done", "Next in" with
    /// the next countdown ("n of total" with an `Alarm.occurrences(_:)` count), or the paused remainder.
    public func lockScreen(_ snapshot: ActivitySnapshot) -> some View {
        CountdownLockScreen(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork, showsSubtitle: showsSubtitle)
    }

    /// The artwork (44 pt, radius 10), or the `timer` symbol in the accent when it is hidden or missing.
    public func expandedLeading(_ snapshot: ActivitySnapshot) -> some View {
        CountdownExpandedLeading(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork)
    }

    /// Stop as an icon (§8.5, §8.7): `Button(intent:)` on 17+, the `stopURL` link on 16.2 … 16.x, nothing without one
    /// or once the alarm is done.
    public func expandedTrailing(_ snapshot: ActivitySnapshot) -> some View {
        StopControl(snapshot: snapshot, accent: accent, compact: true)
    }

    /// The title over the phase: the live countdown ("Next in" while waiting, "n of total" with a count), "Time's up",
    /// "Done" or the paused remainder; one accessibility element (R-27).
    public func expandedCenter(_ snapshot: ActivitySnapshot) -> some View {
        CountdownExpandedCenter(snapshot: snapshot, accent: accent)
    }

    /// A linear progress bar: live while counting or waiting, full once the time is up, dimmed when done or paused.
    public func expandedBottom(_ snapshot: ActivitySnapshot) -> some View {
        TimerProgress(display: CountdownDisplay(snapshot), accent: accent, circular: false)
    }

    /// The artwork (20 pt, radius 5), or the `timer` symbol in the accent when it is hidden or missing.
    public func compactLeading(_ snapshot: ActivitySnapshot) -> some View {
        CountdownCompactLeading(snapshot: snapshot, accent: accent, showsArtwork: showsArtwork)
    }

    /// The phase in caption type and the accent: the live countdown, "Up!" once the time is up, "Done", or the paused
    /// remainder.
    public func compactTrailing(_ snapshot: ActivitySnapshot) -> some View {
        CountdownText(display: CountdownDisplay(snapshot), compact: true)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
    }

    /// A progress ring while counting or waiting; a bell once the time is up, a check when done, a pause sign when
    /// paused.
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
