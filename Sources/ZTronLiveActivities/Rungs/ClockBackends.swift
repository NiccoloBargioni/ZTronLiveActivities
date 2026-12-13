#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The clock seam of the system services (SPEC §3.2 `Rungs/ClockBackends.swift`): AlarmKit on iOS 26+, the private
/// rung when it is compiled in and eligible (§7.6), nothing otherwise. A concrete enum-like dispatch, not an existential.
///
/// The AlarmKit rung's state lives in one `AlarmKitIDStore` per services value (Appendix C-17); the 26-only rung value
/// itself is built per call over it, because a stored property cannot be less available than its owner. The private
/// rung's state (its once-per-process eligibility, its id map) lives in one `PrivateClockState` the same way
/// (Appendix C-26); `SystemEngine.services` makes this the one shared instance of a process.
package struct SystemClockBackend: ClockBackend {
    /// The UUID → `AlarmID` map and the probe seam of rung A, beside the registry under `storageURL`.
    package let alarmKitIDs: AlarmKitIDStore
    #if ZTRON_PRIVATE_ALARMS
    /// Rung B's eligibility and id map (§7.6); consulted only below iOS 26.
    package let privateClock: PrivateClockState<SystemPrivateClockRuntime>
    #endif

    package init(storageURL: URL) {
        alarmKitIDs = AlarmKitIDStore(storageURL: storageURL)
        #if ZTRON_PRIVATE_ALARMS
        privateClock = PrivateClockState(runtime: SystemPrivateClockRuntime(), storageURL: storageURL)
        #endif
    }

    @available(iOS 26.0, *)
    private var alarmKit: AlarmKitRung { AlarmKitRung(store: alarmKitIDs) }

    #if ZTRON_PRIVATE_ALARMS
    private var privateRung: PrivateClockRung<SystemPrivateClockRuntime> { PrivateClockRung(state: privateClock) }
    #endif

    package var rung: DeliveryRung? {
        get async {
            if #available(iOS 26.0, *) {
                if let rung = await alarmKit.rung { return rung }
            }
            #if ZTRON_PRIVATE_ALARMS
            return await privateRung.rung
            #else
            return nil
            #endif
        }
    }

    package func authorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await alarmKit.authorization() }
        #if ZTRON_PRIVATE_ALARMS
        return await privateRung.authorization()
        #else
        return .unavailable
        #endif
    }

    package func requestAuthorization() async -> Authorization.Status {
        if #available(iOS 26.0, *) { return await alarmKit.requestAuthorization() }
        #if ZTRON_PRIVATE_ALARMS
        return await privateRung.requestAuthorization()
        #else
        return .unavailable
        #endif
    }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        if #available(iOS 26.0, *) { return try await alarmKit.schedule(alarm, sound: sound) }
        #if ZTRON_PRIVATE_ALARMS
        try await privateRung.schedule(alarm, sound: sound)
        #else
        throw AlarmError.backend("no clock backend on this platform")
        #endif
    }

    package func cancel(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { return try alarmKit.cancel(id) }
        #if ZTRON_PRIVATE_ALARMS
        try privateRung.cancel(id)
        #endif
    }

    package func stop(_ id: AlarmID) throws {
        if #available(iOS 26.0, *) { return try alarmKit.stop(id) }
        #if ZTRON_PRIVATE_ALARMS
        try privateRung.stop(id)
        #endif
    }

    package var updates: AsyncStream<ClockBackendUpdate> {
        if #available(iOS 26.0, *) { return alarmKit.updates }
        #if ZTRON_PRIVATE_ALARMS
        return privateRung.updates
        #else
        return AsyncStream { continuation in continuation.finish() }
        #endif
    }

    package func scheduledIDs() async -> Set<AlarmID>? {
        if #available(iOS 26.0, *) { return await alarmKit.scheduledIDs() }
        #if ZTRON_PRIVATE_ALARMS
        return await privateRung.scheduledIDs()
        #else
        return nil
        #endif
    }
}
#endif
