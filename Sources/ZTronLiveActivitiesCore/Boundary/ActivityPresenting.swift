import Foundation

/// The phases the engine produces for a Live Activity (SPEC §5.3); `ActivityPhase` in the Activity module adds
/// `.paused`, which only AlarmKit produces.
public enum ActivityPhaseSnapshot: Hashable, Sendable, Codable {
    case counting(start: Date, fire: Date)
    case ringing(since: Date)
    case finished(at: Date)
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
}

/// Live Activities, 16.2+ (SPEC §5.3); the conformer below 16.2 reports `.unavailable` and does nothing.
public protocol ActivityPresenting: Sendable {
    /// `.unavailable` below iOS 16.2 or without `NSSupportsLiveActivities`.
    func enabled() async -> Authorization.Status
    /// Returns the activity id; throws `AlarmError.backend` (for example on `.visibility`).
    func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String
    func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async
    /// `dismissAfter == nil` means `.immediate`.
    func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async
    func activeIDs() async -> [String]
}
