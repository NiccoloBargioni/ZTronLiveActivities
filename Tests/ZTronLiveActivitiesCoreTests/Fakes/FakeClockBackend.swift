import Foundation
@testable import ZTronLiveActivitiesCore

/// Rungs A and B as a recording fake (SPEC §5.1): the rung and authorization the test sets, the alarms it holds, an
/// `updates` stream the test drives, and switches that make `schedule`, `cancel` or `stop` throw.
final class FakeClockBackend: ClockBackend, @unchecked Sendable {
    struct State {
        var rung: DeliveryRung?
        var authorization: Authorization.Status = .unavailable
        var requested: Authorization.Status = .unavailable
        var held: [AlarmID: ScheduledAlarm] = [:]
        var scheduleFailure: Error?
        var cancelFailure: Error?
        var stopFailure: Error?
        var listsIDs = true
        var cancelled: [AlarmID] = []
        /// `DispatchTime` uptime of every `cancel`, for T-PRF-1 (SPEC §11: the fakes record the time).
        var cancelTimes: [UInt64] = []
        var stopped: [AlarmID] = []
        var sounds: [AlarmID: SoundAsset] = [:]
    }

    let state = Locked(State())
    let log: CallLog
    let updates: AsyncStream<ClockBackendUpdate>
    private let continuation: AsyncStream<ClockBackendUpdate>.Continuation

    init(log: CallLog) {
        self.log = log
        (updates, continuation) = AsyncStream.makeStream(of: ClockBackendUpdate.self)
    }

    var rung: DeliveryRung? {
        get async {
            log.record("clock.rung")
            return state.read(\.rung)
        }
    }

    func authorization() async -> Authorization.Status {
        log.record("clock.authorization")
        return state.read(\.authorization)
    }

    func requestAuthorization() async -> Authorization.Status {
        log.record("clock.requestAuthorization")
        return state.read(\.requested)
    }

    func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        log.record("clock.schedule(\(alarm.id))")
        try state.modify { state in
            if let failure = state.scheduleFailure { throw failure }
            state.held[alarm.id] = alarm
            state.sounds[alarm.id] = sound
        }
    }

    func cancel(_ id: AlarmID) throws {
        let now = DispatchTime.now().uptimeNanoseconds
        log.record("clock.cancel(\(id))")
        try state.modify { state in
            state.cancelled.append(id)
            state.cancelTimes.append(now)
            if let failure = state.cancelFailure { throw failure }
            state.held[id] = nil
        }
    }

    func stop(_ id: AlarmID) throws {
        log.record("clock.stop(\(id))")
        try state.modify { state in
            state.stopped.append(id)
            if let failure = state.stopFailure { throw failure }
        }
    }

    func scheduledIDs() async -> Set<AlarmID>? {
        log.record("clock.scheduledIDs")
        return state.read { $0.listsIDs ? Set($0.held.keys) : nil }
    }

    // MARK: Test controls

    func send(_ update: ClockBackendUpdate) { continuation.yield(update) }

    func set(rung: DeliveryRung?, authorization: Authorization.Status = .authorized, requested: Authorization.Status? = nil) {
        state.modify { $0.rung = rung; $0.authorization = authorization; $0.requested = requested ?? authorization }
    }

    var held: [AlarmID: ScheduledAlarm] { state.read(\.held) }
    var cancelled: [AlarmID] { state.read(\.cancelled) }
    var cancelTimes: [UInt64] { state.read(\.cancelTimes) }
    var stopped: [AlarmID] { state.read(\.stopped) }
    var sounds: [AlarmID: SoundAsset] { state.read(\.sounds) }

    /// The user removed the alarm in the system UI: it is no longer held.
    func forget(_ id: AlarmID) { state.modify { $0.held[id] = nil } }
}
