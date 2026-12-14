import Foundation

/// The composition of every service seam (SPEC §5.7). The engine is generic over it and never stores an existential.
public protocol AlarmServices: Sendable {
    /// The clock backend of rungs A and B (§5.1).
    associatedtype Clock: ClockBackend
    /// The local notification center of rungs C and D (§5.2).
    associatedtype Notifications: NotificationScheduling
    /// The Live Activity presenter (§5.3).
    associatedtype Activities: ActivityPresenting
    /// The in-process ringer of rung E (§5.4).
    associatedtype Ringer: AlarmRinger
    /// The Silent Mode and Focus probes (§5.5).
    associatedtype Probe: AudibilityProbing
    /// The wall clock (§5.6).
    associatedtype Time: TimeSource

    /// Rungs A and B and the AlarmKit permission; the engine observes its `updates` from `activate()` on.
    var clock: Clock { get }
    /// Rungs C and D and the notification, time-sensitive and critical alert permissions (§6.3).
    var notifications: Notifications { get }
    /// The alarms' Live Activities (D-9, §8.6) and their permission.
    var activities: Activities { get }
    /// In-process rings and the keep-alive loop (§6.4).
    var ringer: Ringer { get }
    /// The audibility probes (§7.5) and the Focus permission.
    var probe: Probe { get }
    /// Every `now` the engine reads and every sleep of its scheduler (§6.1).
    var time: Time { get }
    /// The app container root (sounds, registry); tests pass a temporary directory.
    var storageURL: URL { get }
    /// The App Group container (artwork), or `nil`.
    var appGroupURL: URL? { get }
    /// Built once from `Bundle.main` by the app module.
    var manifest: HostManifest { get }
}
