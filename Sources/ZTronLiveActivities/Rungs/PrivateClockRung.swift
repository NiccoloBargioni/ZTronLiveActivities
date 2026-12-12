#if os(iOS) && ZTRON_PRIVATE_ALARMS
import Foundation
import ObjectiveC
import ZTronLiveActivitiesCore

/// Rung B: the Clock app's MobileTimer framework through the Objective-C runtime, iOS ≤ 16.4 only, probe-first
/// (SPEC §7.6). Compiled only with ZTRON_PRIVATE_ALARMS=1; default builds carry none of this text (T-PRV-1). P8.
package struct PrivateClockRung: ClockBackend {
    /// The author's cutoff (SPEC §7.6): the rung is never eligible above this version.
    package static let maximumVersion = OperatingSystemVersion(majorVersion: 16, minorVersion: 4, patchVersion: 99)

    package init() {}

    package var rung: DeliveryRung? {
        get async { nil }
    }

    package func authorization() async -> Authorization.Status { .unavailable }

    package func requestAuthorization() async -> Authorization.Status { .unavailable }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        throw AlarmError.backend("the private clock rung arrives at P8")
    }

    package func cancel(_ id: AlarmID) throws {}

    package func stop(_ id: AlarmID) throws {}

    package var updates: AsyncStream<ClockBackendUpdate> {
        AsyncStream { continuation in continuation.finish() }
    }
}
#endif
