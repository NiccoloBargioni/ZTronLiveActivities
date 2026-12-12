import Foundation

/// Who or what stopped a ring (SPEC §4.2).
public enum StopSource: Hashable, Sendable, Codable {
    /// The user: a Stop action, the Live Activity button or the system alarm UI.
    case user
    /// The host called `stop` or `cancel`.
    case host
    /// The `ringsUntilStopped(timeout:)` timeout passed.
    case timeout
    /// A periodic alarm's next occurrence was one second away.
    case nextOccurrence
}

/// What happened to an alarm's Live Activity (SPEC §4.2, D-9).
public enum LiveActivityStatus: Hashable, Sendable {
    case requested(id: String)
    case deferred(reason: String)
    case updated
    case ended
    case unavailable(reason: String)
}

/// The events of an alarm's life (SPEC §4.2, §6.1).
public enum AlarmEvent: Hashable, Sendable {
    case scheduled(Delivery)
    /// `occurrence` is 1-based.
    case fired(occurrence: Int, at: Date)
    /// The in-process ringer started, or AlarmKit reported `.alerting`.
    case ringing(occurrence: Int)
    case stopped(StopSource)
    case cancelled
    /// No occurrence is left.
    case completed
    case degraded(from: DeliveryRung, to: DeliveryRung, reason: String)
    case liveActivity(LiveActivityStatus)
    /// A schedule or re-materialisation failed; a programmatic caller also receives the error as a throw.
    case failed(AlarmError)
}
