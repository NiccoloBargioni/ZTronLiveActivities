import Foundation
@testable import ZTronLiveActivitiesCore

/// The Live Activity presenter as a recording fake (SPEC §5.3): the enablement the test sets, every request, update
/// and end, the ids it reports as active, and a switch that makes `request` throw.
final class FakeActivities: ActivityPresenting, @unchecked Sendable {
    struct Request: Hashable { let alarm: ScheduledAlarm; let phase: ActivityPhaseSnapshot; let staleDate: Date? }
    struct Update: Hashable { let id: String; let phase: ActivityPhaseSnapshot; let staleDate: Date? }
    struct End: Hashable { let id: String; let phase: ActivityPhaseSnapshot?; let dismissAfter: Date? }

    struct State {
        var enabled: Authorization.Status = .authorized
        var requests: [Request] = []
        var updates: [Update] = []
        var ends: [End] = []
        var active: [String] = []
        var requestFailure: Error?
        var counter = 0
    }

    let state = Locked(State())
    let log: CallLog
    /// Closed by a test to park `request` / `update` / `end` mid-call.
    let requestGate = Gate()
    let updateGate = Gate()
    let endGate = Gate()

    init(log: CallLog) { self.log = log }

    func enabled() async -> Authorization.Status {
        log.record("activities.enabled")
        return state.read(\.enabled)
    }

    func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String {
        log.record("activities.request(\(alarm.id))")
        await requestGate.pass()
        return try state.modify { state in
            if let failure = state.requestFailure { throw failure }
            state.counter += 1
            let id = "activity-\(state.counter)"
            state.requests.append(Request(alarm: alarm, phase: phase, staleDate: staleDate))
            state.active.append(id)
            return id
        }
    }

    func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async {
        log.record("activities.update(\(activityID))")
        await updateGate.pass()
        state.modify { $0.updates.append(Update(id: activityID, phase: phase, staleDate: staleDate)) }
    }

    func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async {
        log.record("activities.end(\(activityID))")
        await endGate.pass()
        state.modify { state in
            state.ends.append(End(id: activityID, phase: phase, dismissAfter: dismissAfter))
            state.active.removeAll { $0 == activityID }
        }
    }

    func activeIDs() async -> [String] {
        log.record("activities.activeIDs")
        return state.read(\.active)
    }

    // MARK: Test controls

    var requests: [Request] { state.read(\.requests) }
    var updates: [Update] { state.read(\.updates) }
    var ends: [End] { state.read(\.ends) }
    var active: [String] { state.read(\.active) }

    func set(enabled: Authorization.Status) { state.modify { $0.enabled = enabled } }
    func failRequests(with error: Error?) { state.modify { $0.requestFailure = error } }
    /// The system holds these ids (an orphan the test plants, or an activity it dismissed).
    func set(active: [String]) { state.modify { $0.active = active } }
}
