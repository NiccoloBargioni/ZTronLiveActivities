#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The clock seam of the system services (SPEC §3.2 `Rungs/ClockBackends.swift`): AlarmKit on iOS 26+, the private
/// rung when it is compiled in and eligible (§7.6), nothing otherwise. A concrete enum-like dispatch, not an existential.
package struct SystemClockBackend: ClockBackend {
    package init() {}

    package var rung: DeliveryRung? {
        get async {
            if #available(iOS 26.0, *) {
                if let rung = await AlarmKitRung().rung { return rung }
            }
            #if ZTRON_PRIVATE_ALARMS
            return await PrivateClockRung().rung
            #else
            return nil
            #endif
        }
    }

    package func authorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await AlarmKitRung().authorization() }
        return .unavailable
    }

    package func requestAuthorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await AlarmKitRung().requestAuthorization() }
        return .unavailable
    }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        if #available(iOS 26.0, *) { return try await AlarmKitRung().schedule(alarm, sound: sound) }
        #if ZTRON_PRIVATE_ALARMS
        try await PrivateClockRung().schedule(alarm, sound: sound)
        #else
        throw AlarmError.backend("no clock backend on this platform")
        #endif
    }

    package func cancel(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { try AlarmKitRung().cancel(id) }
    }

    package func stop(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { try AlarmKitRung().stop(id) }
    }

    package var updates: AsyncStream<ClockBackendUpdate> {
        if #available(iOS 26.0, *) { return AlarmKitRung().updates }
        return AsyncStream { continuation in continuation.finish() }
    }
}
#endif
