#if os(iOS)
import ActivityKit
import AlarmKit
import CoreGraphics
import Foundation
import ZTronLiveActivitiesCore

/// What a Live Activity shows (SPEC §8.1).
public enum ActivityPhase: Hashable, Sendable {
    /// Counting down from `start` to `fire`: one-shot and weekly alarms, and AlarmKit countdowns.
    case counting(start: Date, fire: Date)
    /// AlarmKit only; v1 never shows a pause button, the case keeps the mapping total.
    /// `remaining` is the countdown's total duration minus the time already elapsed.
    case paused(remaining: Span)
    /// Ringing since `since`: the fire date, or for an AlarmKit alert the moment the snapshot was built.
    case ringing(since: Date)
    /// The alarm completed at `at`, its last fire; the package's activity ends on it, dismissed 15 min later (§8.6).
    case finished(at: Date)
    /// Periodic alarms.
    /// Waiting for the `next` fire; fires are `interval` apart, `occurrence` is the 1-based number of `next`, `total`
    /// the `Alarm.occurrences(_:)` count (`nil` without one).
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
}

/// The value every `ActivityPresentation` receives (SPEC §8.1), built from either attribute type.
public struct ActivitySnapshot: Hashable, Sendable {
    /// The alarm the activity belongs to (§4.1).
    public let alarmID: AlarmID
    /// The alarm's title (≤ 120 characters, I-2); empty when it has none.
    public let title: String
    /// The alarm's subtitle (≤ 120 characters, I-2); empty when it has none.
    public let subtitle: String
    /// The name the artwork was stored under with `AlarmCenter.storeArtwork(_:named:)`; `nil` without artwork. Decode
    /// it with `artwork(maxPixels:)`.
    public let artworkName: String?
    /// What the activity shows now (§8.1).
    public let phase: ActivityPhase
    /// Whether the system marked the activity stale (`ActivityViewContext.isStale`); the package's activity goes stale
    /// at the fire, or at the next fire while waiting (§8.6). `CountdownPresentation` shows a stale `.counting` as
    /// "Time's up".
    public let isStale: Bool
    /// The 16.x deep link; `nil` when the host declares no scheme.
    public let stopURL: URL?

    /// Every field as given; what the widget tests render phases from (`.paused` has no `ActivityPhaseSnapshot` form).
    package init(alarmID: AlarmID, title: String, subtitle: String, artworkName: String?, phase: ActivityPhase,
                 isStale: Bool, stopURL: URL?) {
        self.alarmID = alarmID
        self.title = title
        self.subtitle = subtitle
        self.artworkName = artworkName
        self.phase = phase
        self.isStale = isStale
        self.stopURL = stopURL
    }

    /// The snapshot of the package's own activity: the attributes' fields, `state.phase` as an `ActivityPhase`, and
    /// `schemeStopURL` as `stopURL`.
    @available(iOS 16.2, *)
    public init(attributes: TimerActivityAttributes, state: TimerActivityAttributes.ContentState, isStale: Bool) {
        alarmID = attributes.alarmID
        title = attributes.title
        subtitle = attributes.subtitle
        artworkName = attributes.artworkName
        phase = ActivityPhase(state.phase)
        self.isStale = isStale
        stopURL = attributes.schemeStopURL
    }

    /// The snapshot of an AlarmKit activity: id, titles and artwork from the metadata (without metadata: the alarm's
    /// UUID string, empty titles, no artwork); `stopURL` is always `nil`.
    /// Countdown → `.counting`, paused → `.paused`, alert → `.ringing(since: now)`.
    @available(iOS 26.0, *)
    public init(alarmAttributes: AlarmAttributes<ZTronAlarmMetadata>, state: AlarmPresentationState, isStale: Bool) {
        let metadata = alarmAttributes.metadata
        alarmID = metadata?.alarmID ?? AlarmID(state.alarmID.uuidString)
        title = metadata?.title ?? ""
        subtitle = metadata?.subtitle ?? ""
        artworkName = metadata?.artworkName
        switch state.mode {
        case .countdown(let countdown):
            phase = .counting(start: countdown.startDate, fire: countdown.fireDate)
        case .paused(let paused):
            phase = .paused(remaining: .seconds(paused.totalCountdownDuration - paused.previouslyElapsedDuration))
        default:
            // `.alert`, and any mode a later SDK adds, shows as ringing.
            phase = .ringing(since: Date())
        }
        self.isStale = isStale
        stopURL = nil
    }

    /// The artwork stored with `AlarmCenter.storeArtwork(_:named:)`, decoded through ImageIO from the App Group the
    /// running process declares in its own `Info.plist` (`ArtworkStore.main`); `nil` without a name, a group or a file.
    public func artwork(maxPixels: Int = 512) -> CGImage? {
        artwork(maxPixels: maxPixels, in: ArtworkStore.main)
    }

    /// `artwork(maxPixels:)` read from `store`, which is evaluated only for a snapshot with a name; `nil` without a name
    /// or a store.
    package func artwork(maxPixels: Int, in store: @autoclosure () -> ArtworkStore?) -> CGImage? {
        guard let artworkName, let store = store() else { return nil }
        return store.image(named: artworkName, maxPixels: maxPixels)
    }
}

extension ActivityPhase {
    /// The engine's phase as the widget's phase.
    package init(_ snapshot: ActivityPhaseSnapshot) {
        switch snapshot {
        case .counting(let start, let fire): self = .counting(start: start, fire: fire)
        case .ringing(let since): self = .ringing(since: since)
        case .finished(let at): self = .finished(at: at)
        case .waiting(let next, let interval, let occurrence, let total):
            self = .waiting(next: next, interval: interval, occurrence: occurrence, total: total)
        }
    }
}
#endif
