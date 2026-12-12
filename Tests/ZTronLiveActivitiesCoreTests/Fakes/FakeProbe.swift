import Foundation
@testable import ZTronLiveActivitiesCore

/// The audibility probes as a fake (SPEC §5.5): the answer and the Focus authorization the test sets.
final class FakeProbe: AudibilityProbing, @unchecked Sendable {
    struct State {
        var audibility: Audibility
        var focus: Authorization.Status = .denied
        var requestedFocus: Authorization.Status = .authorized
        var probes = 0
    }

    let state: Locked<State>
    let log: CallLog

    init(log: CallLog, now: Date) {
        self.log = log
        state = Locked(State(audibility: Audibility(silentMode: .unknown, focus: .unknown, probedAt: now)))
    }

    func probe() async -> Audibility {
        log.record("probe.probe")
        return state.modify { $0.probes += 1; return $0.audibility }
    }

    func focusAuthorization() async -> Authorization.Status {
        log.record("probe.focusAuthorization")
        return state.read(\.focus)
    }

    func requestFocusAuthorization() async -> Authorization.Status {
        log.record("probe.requestFocusAuthorization")
        return state.read(\.requestedFocus)
    }

    // MARK: Test controls

    var probes: Int { state.read(\.probes) }

    func set(_ audibility: Audibility) { state.modify { $0.audibility = audibility } }
    func set(focus: Authorization.Status, requested: Authorization.Status = .authorized) {
        state.modify { $0.focus = focus; $0.requestedFocus = requested }
    }
}
