#if os(iOS)
import ActivityKit
import AlarmKit
import CoreGraphics
import Foundation
import ZTronLiveActivitiesCore

/// What a Live Activity shows (SPEC §8.1).
public enum ActivityPhase: Hashable, Sendable {
    case counting(start: Date, fire: Date)
    /// AlarmKit only; v1 never shows a pause button, the case keeps the mapping total.
    case paused(remaining: Span)
    case ringing(since: Date)
    case finished(at: Date)
    /// Periodic alarms.
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
}

/// The value every `ActivityPresentation` receives (SPEC §8.1), built from either attribute type.
public struct ActivitySnapshot: Hashable, Sendable {
    public let alarmID: AlarmID
    public let title: String
    public let subtitle: String
    public let artworkName: String?
    public let phase: ActivityPhase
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
