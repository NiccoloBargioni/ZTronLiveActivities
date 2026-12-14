import Foundation

/// What a clock backend reports (SPEC §5.1).
public enum ClockBackendUpdate: Hashable, Sendable {
    /// The system now holds an alarm for the id; the engine takes no action on it.
    case scheduled(AlarmID)
    /// The system alarm rings: the fire of the alarm's latest occurrence due by now (one second of delivery slack
    /// allowed); nothing when that occurrence already fired or none is due yet (I-6).
    case alerting(AlarmID)
    /// The system no longer holds the alarm; for one still registered, the user stopped or deleted it (§4.6 step 4).
    case removed(AlarmID)
}

/// Rungs A and B: a system-owned alarm clock (SPEC §5.1). One-shot and weekly alarms only (D-6).
///
/// Evolution rule (frozen): later versions add requirements only with default implementations.
public protocol ClockBackend: Sendable {
    /// `.alarmKit`, `.privateClock`, or `nil` when the rung is unavailable in this process.
    var rung: DeliveryRung? { get async }
    /// The rung's permission, read without prompting; it becomes `Authorization.alarms` when the rung is A and the
    /// host declares `NSAlarmKitUsageDescription` (§6.3).
    func authorization() async -> Authorization.Status
    /// May prompt for the rung's permission (AlarmKit's, §6.3 step 2) and returns the result; the engine calls it only
    /// from `AlarmCenter.requestAuthorization()`, on rung A with `NSAlarmKitUsageDescription` declared.
    func requestAuthorization() async -> Authorization.Status
    /// Schedules a one-shot or weekly alarm; throws `AlarmError`.
    func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws
    /// Synchronous (F-1).
    func cancel(_ id: AlarmID) throws
    /// Stops alerting; a weekly recurrence stays.
    func stop(_ id: AlarmID) throws
    /// What the system reports while the app is alive (§7.2), observed by the engine from `activate()` on; a backend
    /// that reports nothing may finish it at once (rung B, §7.6).
    var updates: AsyncStream<ClockBackendUpdate> { get }
    /// The ids of the alarms the system holds right now, for the one-shot comparison of §4.6 step (4); `nil` when the
    /// backend cannot list them (the ladder then relies on `updates` alone). Appendix C-9: added with a default.
    func scheduledIDs() async -> Set<AlarmID>?
}

extension ClockBackend {
    /// Unknown: no comparison is made.
    public func scheduledIDs() async -> Set<AlarmID>? { nil }
}
