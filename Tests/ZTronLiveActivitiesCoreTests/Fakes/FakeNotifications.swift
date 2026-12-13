import Foundation
@testable import ZTronLiveActivitiesCore

/// Rungs C and D as a recording fake (SPEC §5.2): pending and delivered identifiers, every spec added, removals, an
/// authorization the test sets, and a switch that makes `add` throw.
final class FakeNotifications: NotificationScheduling, @unchecked Sendable {
    struct State {
        var authorization = Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .unavailable,
                                          alarms: .unavailable, liveActivities: .unavailable, focusStatus: .unavailable)
        var requested: Authorization?
        var added: [NotificationRequestSpec] = []
        var pending: [NotificationRequestSpec] = []
        var delivered: [(identifier: String, date: Date)] = []
        var removals: [[String]] = []
        /// `DispatchTime` uptime of every `remove(identifiers:)`, for T-PRF-1 (SPEC §11: the fakes record the time).
        var removalTimes: [UInt64] = []
        var addFailure: Error?
        var categoryRegistrations = 0
    }

    let state = Locked(State())
    let log: CallLog
    /// Closed by a test to park `add` / `pendingIdentifiers` / `deliveredIdentifiers` mid-call.
    let addGate = Gate()
    let pendingGate = Gate()
    let deliveredGate = Gate()

    init(log: CallLog) { self.log = log }

    func authorization() async -> Authorization {
        log.record("notifications.authorization")
        return state.read(\.authorization)
    }

    func requestAuthorization(critical: Bool) async -> Authorization {
        log.record("notifications.requestAuthorization(critical: \(critical))")
        return state.read { $0.requested ?? $0.authorization }
    }

    func add(_ requests: [NotificationRequestSpec]) async throws {
        log.record("notifications.add(\(requests.map(\.identifier)))")
        await addGate.pass()
        try state.modify { state in
            if let failure = state.addFailure { throw failure }
            state.added += requests
            state.pending.removeAll { spec in requests.contains { $0.identifier == spec.identifier } }
            state.pending += requests
        }
    }

    func remove(identifiers: [String]) {
        let now = DispatchTime.now().uptimeNanoseconds
        log.record("notifications.remove(\(identifiers.sorted()))")
        state.modify { state in
            state.removals.append(identifiers.sorted())
            state.removalTimes.append(now)
            state.pending.removeAll { identifiers.contains($0.identifier) }
            state.delivered.removeAll { identifiers.contains($0.identifier) }
        }
    }

    func pendingIdentifiers() async -> [String] {
        log.record("notifications.pending")
        await pendingGate.pass()
        return state.read { $0.pending.map(\.identifier) }
    }

    func deliveredIdentifiers() async -> [(identifier: String, date: Date)] {
        log.record("notifications.delivered")
        await deliveredGate.pass()
        return state.read(\.delivered)
    }

    func registerCategories() {
        log.record("notifications.registerCategories")
        state.modify { $0.categoryRegistrations += 1 }
    }

    // MARK: Test controls

    var pending: [String] { state.read { $0.pending.map(\.identifier) } }
    var pendingSpecs: [NotificationRequestSpec] { state.read(\.pending) }
    var added: [NotificationRequestSpec] { state.read(\.added) }
    var removals: [[String]] { state.read(\.removals) }
    var removalTimes: [UInt64] { state.read(\.removalTimes) }
    var removed: Set<String> { Set(removals.flatMap { $0 }) }
    var delivered: [String] { state.read { $0.delivered.map(\.identifier) } }

    func spec(_ identifier: String) -> NotificationRequestSpec? { state.read { $0.pending.first { $0.identifier == identifier } } }

    /// The system delivered `identifier` at `date`: it leaves pending and joins delivered.
    func deliver(_ identifier: String, at date: Date) {
        state.modify { state in
            state.pending.removeAll { $0.identifier == identifier }
            state.delivered.append((identifier, date))
        }
    }

    /// The system lost `identifiers` (they are pending no more, delivered neither).
    func drop(_ identifiers: [String]) {
        state.modify { state in state.pending.removeAll { identifiers.contains($0.identifier) } }
    }

    func set(_ authorization: Authorization, requested: Authorization? = nil) {
        state.modify { $0.authorization = authorization; $0.requested = requested }
    }

    func failAdds(with error: Error?) { state.modify { $0.addFailure = error } }
}
