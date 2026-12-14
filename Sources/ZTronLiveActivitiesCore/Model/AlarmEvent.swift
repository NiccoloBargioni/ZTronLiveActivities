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
    /// The engine requested an activity; `id` is its ActivityKit id, which `AlarmTicket.liveActivityID` reports.
    case requested(id: String)
    /// No activity yet: `reason` names the unmet D-9 condition or the request's error; reconciliation tries again.
    case deferred(reason: String)
    /// The engine updated the activity: ringing at a fire, or the next occurrence of a recurring alarm.
    case updated
    /// The engine ended the activity with the alarm (at once, or showing `.finished` until 15 min after the fire,
    /// §8.6), or reconciliation found the system had dropped it.
    case ended
    /// The presenter reports Live Activities unavailable on this host: below iOS 16.2 or without
    /// `NSSupportsLiveActivities` (§5.3).
    case unavailable(reason: String)
}

/// The events of an alarm's life (SPEC §4.2, §6.1).
public enum AlarmEvent: Hashable, Sendable {
    /// The alarm was placed; the `Delivery` names its rung and what that rung guarantees (D-3).
    case scheduled(Delivery)
    /// `occurrence` is 1-based.
    case fired(occurrence: Int, at: Date)
    /// The in-process ringer started, or AlarmKit reported `.alerting`.
    case ringing(occurrence: Int)
    /// A ring was stopped; the source says by whom or why.
    case stopped(StopSource)
    /// The alarm was cancelled with every future occurrence (§6.1); its event stream then finishes, unless the id is
    /// being scheduled again, which replaces the alarm (§4.1).
    case cancelled
    /// No occurrence is left.
    case completed
    /// The alarm moved from rung `from` to rung `to`; `reason` says why `from` failed or stopped being eligible (D-5).
    case degraded(from: DeliveryRung, to: DeliveryRung, reason: String)
    /// What happened to the alarm's Live Activity (D-9).
    case liveActivity(LiveActivityStatus)
    /// A schedule or re-materialisation failed; a programmatic caller also receives the error as a throw.
    case failed(AlarmError)
}
