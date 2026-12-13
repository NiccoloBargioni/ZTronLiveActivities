#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The clock seam of the system services (SPEC §3.2 `Rungs/ClockBackends.swift`): AlarmKit on iOS 26+, the private
/// rung when it is compiled in and eligible (§7.6), nothing otherwise. A concrete enum-like dispatch, not an existential.
///
/// The AlarmKit rung's state lives in one `AlarmKitIDStore` per services value (Appendix C-17); the 26-only rung value
/// itself is built per call over it, because a stored property cannot be less available than its owner.
package struct SystemClockBackend: ClockBackend {
    /// The UUID → `AlarmID` map and the probe seam of rung A, beside the registry under `storageURL`.
    package let alarmKitIDs: AlarmKitIDStore

    package init(storageURL: URL) {
        alarmKitIDs = AlarmKitIDStore(storageURL: storageURL)
    }

    @available(iOS 26.0, *)
    private var alarmKit: AlarmKitRung { AlarmKitRung(store: alarmKitIDs) }

    package var rung: DeliveryRung? {
        get async {
            if #available(iOS 26.0, *) {
                if let rung = await alarmKit.rung { return rung }
            }
            #if ZTRON_PRIVATE_ALARMS
            return await PrivateClockRung().rung
            #else
            return nil
            #endif
        }
    }

    package func authorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await alarmKit.authorization() }
        return .unavailable
    }

    package func requestAuthorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await alarmKit.requestAuthorization() }
        return .unavailable
    }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        if #available(iOS 26.0, *) { return try await alarmKit.schedule(alarm, sound: sound) }
        #if ZTRON_PRIVATE_ALARMS
        try await PrivateClockRung().schedule(alarm, sound: sound)
        #else
        throw AlarmError.backend("no clock backend on this platform")
        #endif
    }

    package func cancel(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { try alarmKit.cancel(id) }
    }

    package func stop(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { try alarmKit.stop(id) }
    }

    package var updates: AsyncStream<ClockBackendUpdate> {
        if #available(iOS 26.0, *) { return alarmKit.updates }
        return AsyncStream { continuation in continuation.finish() }
    }

    package func scheduledIDs() async -> Set<AlarmID>? {
        if #available(iOS 26.0, *) { return await alarmKit.scheduledIDs() }
        return nil
    }
}
#endif
