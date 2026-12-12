import Foundation

/// The one place state lives (SPEC §6.1): registry, budget, ladder, scheduler, events, audibility.
///
/// `AlarmCenter` (app module) fronts `Engine<SystemServices>`; Core tests build `Engine<FakeServices>`.
package actor Engine<Services: AlarmServices> {
    package let services: Services
    package private(set) var isActivated = false

    package init(services: Services) {
        self.services = services
    }

    // MARK: Lifecycle (P3)

    /// Idempotent; loads the registry, starts the scheduler and the observers, reconciles. Never prompts.
    package func activate() {
        isActivated = true
    }

    /// §4.6 reconciliation on demand.
    package func reconcile() async {}

    // MARK: Scheduling (P3)

    package func schedule(_ alarm: Alarm, keepAlive: Bool, criticalAlerts: Bool) async throws -> AlarmTicket {
        guard isActivated else { throw AlarmError.notActivated }
        throw AlarmError.backend("the engine arrives at P3")
    }

    package func cancel(_ id: AlarmID) async {}

    package func cancelAll() async {}

    package func stop(_ id: AlarmID) async {}

    package func ticket(_ id: AlarmID) -> AlarmTicket? { nil }

    package var tickets: [AlarmTicket] { [] }

    // MARK: Observation (P3)

    package func events(of id: AlarmID) -> AsyncStream<AlarmEvent> {
        AsyncStream { continuation in continuation.finish() }
    }

    package func events() -> AsyncStream<(id: AlarmID, event: AlarmEvent)> {
        AsyncStream { continuation in continuation.finish() }
    }

    package func audibility() -> AsyncStream<Audibility> {
        AsyncStream { continuation in continuation.finish() }
    }

    package func probeAudibility() async -> Audibility {
        await services.probe.probe()
    }

    // MARK: Permissions (P3)

    package func requestAuthorization(critical: Bool) async -> Authorization {
        await services.notifications.requestAuthorization(critical: critical)
    }

    package func authorization() async -> Authorization {
        await services.notifications.authorization()
    }
}
