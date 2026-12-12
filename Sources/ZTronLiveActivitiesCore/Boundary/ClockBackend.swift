import Foundation

/// What a clock backend reports (SPEC §5.1).
public enum ClockBackendUpdate: Hashable, Sendable {
    case scheduled(AlarmID)
    case alerting(AlarmID)
    case removed(AlarmID)
}

/// Rungs A and B: a system-owned alarm clock (SPEC §5.1). One-shot and weekly alarms only (D-6).
///
/// Evolution rule (frozen): later versions add requirements only with default implementations.
public protocol ClockBackend: Sendable {
    /// `.alarmKit`, `.privateClock`, or `nil` when the rung is unavailable in this process.
    var rung: DeliveryRung? { get async }
    func authorization() async -> Authorization.Status
    func requestAuthorization() async -> Authorization.Status
    /// Schedules a one-shot or weekly alarm; throws `AlarmError`.
    func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws
    /// Synchronous (F-1).
    func cancel(_ id: AlarmID) throws
    /// Stops alerting; a weekly recurrence stays.
    func stop(_ id: AlarmID) throws
    var updates: AsyncStream<ClockBackendUpdate> { get }
}
