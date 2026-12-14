import Foundation

/// The phases the engine produces for a Live Activity (SPEC §5.3); `ActivityPhase` in the Activity module adds
/// `.paused`, which only AlarmKit produces.
public enum ActivityPhaseSnapshot: Hashable, Sendable, Codable {
    /// Before a one-shot or weekly alarm rings: the countdown from `start` (when it was scheduled) to `fire`.
    case counting(start: Date, fire: Date)
    /// The alarm rings; `since` is the fire date of the ringing occurrence.
    case ringing(since: Date)
    /// The alarm is over; `at` is the date of its last occurrence. The phase an activity ends with, shown until
    /// `dismissAfter` (§8.6).
    case finished(at: Date)
    /// A periodic alarm before its `next` fire date: the `interval`, the 1-based number of that `occurrence`, and the
    /// `total` of a `.count` bound (`nil` for `.never` and `.date`).
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
}

/// Live Activities, 16.2+ (SPEC §5.3); the conformer below 16.2 reports `.unavailable` and does nothing.
public protocol ActivityPresenting: Sendable {
    /// `.unavailable` below iOS 16.2 or without `NSSupportsLiveActivities`.
    func enabled() async -> Authorization.Status
    /// Returns the activity id; throws `AlarmError.backend` (for example on `.visibility`).
    func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String
    /// Shows `phase` on the activity `activityID`; `staleDate` is when it turns stale, `nil` for never (§8.6).
    func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async
    /// `dismissAfter == nil` means `.immediate`.
    func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async
    /// The ids of this presenter's activities the system still holds; reconciliation ends the ones no alarm owns and
    /// forgets the alarms' ids it lacks (§4.6 step 5).
    func activeIDs() async -> [String]
}
