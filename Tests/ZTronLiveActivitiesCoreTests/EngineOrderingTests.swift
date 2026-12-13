import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// P4 review (SPEC §4.6, R-08): `.fired` precedes `.completed` on the per-alarm stream whatever interleaves. The first
/// reconciliation runs to its end before the fire loop starts, and a fire emits `.fired` before its first suspension.
@Suite struct EngineOrderingTests {
    static let t0 = Harness.t0

    /// A notification delivered while the app was dead: discovery alone fires and completes the alarm; the fire loop,
    /// started only after reconciliation, never sees the due occurrence (before the fix, the loop fired it at the
    /// occurrence date while discovery was suspended, and its late `.fired` reached a finished stream).
    @Test func launchDiscoveryIsNotRacedByTheFireLoop() async throws {
        let h = Harness()
        defer { h.remove() }
        await h.engine.activate()
        let id: AlarmID = "late"
        _ = try await h.engine.schedule(.countdown(id, .minutes(10)), keepAlive: false, criticalAlerts: false)
        await h.engine.shutdown()
        let fire = Self.t0.addingTimeInterval(600)
        let delivered = fire.addingTimeInterval(5)
        h.notifications.deliver("ztron.late.1.0", at: delivered)
        h.time.advance(to: fire.addingTimeInterval(120))
        let relaunched = h.relaunched()
        var events = await relaunched.events(of: id).makeAsyncIterator()
        let topUps = h.log.matching("notifications.pending").count
        h.notifications.deliveredGate.close(parking: 1)
        let activating = Task { await relaunched.activate() }
        await h.notifications.deliveredGate.awaitParked()
        for _ in 0 ..< 50 { await Task.yield() }
        // While discovery is parked no fire has topped up the slots and nothing has rung: the loop is not running yet.
        #expect(h.log.matching("notifications.pending").count == topUps)
        #expect(h.ringer.rings.isEmpty)
        h.notifications.deliveredGate.open()
        await activating.value
        #expect(await next(&events) == .fired(occurrence: 1, at: delivered))
        #expect(await next(&events) == .completed)
        #expect(await events.next() == nil)
        #expect(h.ringer.rings.isEmpty)
        #expect(await relaunched.tickets.isEmpty)
        await relaunched.shutdown()
    }

    /// A reconciliation that interleaves with a fire's top-up completes the fired one-shot; its `.completed` follows
    /// the `.fired` (before the fix, `.fired` went out after the top-up and found the stream finished).
    @Test func firedPrecedesCompletedWhenReconciliationInterleavesWithTheTopUp() async throws {
        try await withHarness { h in
            let id: AlarmID = "chime"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)), keepAlive: false, criticalAlerts: false)
            _ = await next(&events)
            h.notifications.pendingGate.close(parking: 1)
            // 45 s past the fire: beyond the chime's 30 s lateness, so the fire emits `.fired` and parks in its top-up.
            h.time.advance(by: 60 + 45)
            await h.notifications.pendingGate.awaitParked()
            await h.engine.reconcile()
            h.notifications.pendingGate.open()
            #expect(await next(&events) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.ringer.rings.isEmpty)
            #expect(await h.engine.tickets.isEmpty)
        }
    }
}
