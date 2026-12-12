#if os(iOS)
import AlarmKit
import Foundation
import ZTronLiveActivitiesCore

/// Rung A over `AlarmManager.shared` (SPEC §7.2). P6.
@available(iOS 26.0, *)
package struct AlarmKitRung: ClockBackend {
    /// Whether `.named` resolves a file in `Library/Sounds` (rung A1); frozen `false` until the G6 probe says otherwise (Appendix C).
    package static let librarySoundsHonoured = false

    package init() {}

    package var rung: DeliveryRung? {
        get async { nil }
    }

    package func authorization() async -> Authorization.Status { .unavailable }

    package func requestAuthorization() async -> Authorization.Status { .unavailable }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        throw AlarmError.backend("the AlarmKit rung arrives at P6")
    }

    package func cancel(_ id: AlarmID) throws {}

    package func stop(_ id: AlarmID) throws {}

    package var updates: AsyncStream<ClockBackendUpdate> {
        AsyncStream { continuation in continuation.finish() }
    }
}
#endif
