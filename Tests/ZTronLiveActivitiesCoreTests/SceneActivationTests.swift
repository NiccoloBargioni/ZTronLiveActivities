import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-UI-3 (SPEC §9.2, Appendix C-21) at the engine: concurrent scene activations share one reconciliation, a later
/// activation runs another, and `reconcile()` keeps running every time.
@Suite struct SceneActivationTests {
    @Test func concurrentActivationsShareOneReconciliation() async throws {
        try await withHarness { h in
            await h.engine.setForeground(false)
            h.log.clear()
            let probes = h.probe.probes
            h.notifications.deliveredGate.close(parking: 1)
            let first = Task { await h.engine.sceneDidActivate() }
            await h.notifications.deliveredGate.awaitParked()
            // Four more arrive while the first reconciliation is parked inside its first system call.
            await withTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 4 { group.addTask { await h.engine.sceneDidActivate() } }
                await Task.yield()
                h.notifications.deliveredGate.open()
                await first.value
            }
            #expect(h.log.matching("notifications.delivered").count == 1)
            #expect(h.log.matching("notifications.pending").count == 1)
            #expect(h.probe.probes == probes + 1)
            #expect(await h.engine.activation == nil)
            #expect(await h.engine.foreground)

            // After it finished, the next activation is a new one; `reconcile()` always runs.
            await h.engine.sceneDidActivate()
            #expect(h.log.matching("notifications.delivered").count == 2 && h.probe.probes == probes + 2)
            await h.engine.reconcile()
            #expect(h.log.matching("notifications.delivered").count == 3 && h.probe.probes == probes + 3)
        }
    }
}
