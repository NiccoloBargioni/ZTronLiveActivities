import Foundation

/// The composition of every service seam (SPEC §5.7). The engine is generic over it and never stores an existential.
public protocol AlarmServices: Sendable {
    associatedtype Clock: ClockBackend
    associatedtype Notifications: NotificationScheduling
    associatedtype Activities: ActivityPresenting
    associatedtype Ringer: AlarmRinger
    associatedtype Probe: AudibilityProbing
    associatedtype Time: TimeSource

    var clock: Clock { get }
    var notifications: Notifications { get }
    var activities: Activities { get }
    var ringer: Ringer { get }
    var probe: Probe { get }
    var time: Time { get }
    /// The app container root (sounds, registry); tests pass a temporary directory.
    var storageURL: URL { get }
    /// The App Group container (artwork), or `nil`.
    var appGroupURL: URL? { get }
    /// Built once from `Bundle.main` by the app module.
    var manifest: HostManifest { get }
}
