import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The engine is reentrant at every `await` (SPEC §12.1): a `cancel` from the host can run while a fire, a stop or a
/// reconciliation is suspended inside a service call. Each test parks a fake mid-call, cancels, releases, and checks
/// that the engine neither touches a stale alarm nor leaves an orphan behind. The last test calls the guards that no
/// interleaving can reach.
@Suite struct EngineReentrancyTests {
    static let t0 = Harness.t0

    @Test func cancelWhileTheRingerStartsSilencesTheOrphanRing() async throws {
        try await withHarness { h in
            let id: AlarmID = "orphan-ring"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.ringer.ringGate.close()
            h.time.advance(by: 60)
            await h.ringer.ringGate.awaitParked()
            await h.engine.cancel(id)
            h.ringer.ringGate.open()
            #expect(await h.time.armed() == .distantFuture, "the fire is over and the loop asleep")
            #expect(h.ringer.stops == 1)
            await collect(&events, until: .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
            #expect(await next(&events) == .cancelled)
            #expect(await events.next() == nil)
            #expect(h.ringer.rings.count == 1)
            #expect(await h.engine.ring == nil)
        }
    }

    /// The ring's end goes out before the ringer is awaited: a cancel while the ringer stops comes after the one
    /// `.stopped`, and nothing follows its `.cancelled`.
    @Test func cancelWhileTheRingerStopsLeavesNothingToFinish() async throws {
        try await withHarness { h in
            let id: AlarmID = "stopping"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            var global = await h.engine.events().makeAsyncIterator()
            let alarm = Alarm.countdown(id, .minutes(1)).ringsUntilStopped(timeout: .seconds(10))
            let ticket = try await h.engine.schedule(alarm, keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close()
            h.time.advance(by: 10)
            await h.ringer.stopGate.awaitParked()
            await h.engine.cancel(id)
            #expect(await next(&events) == .stopped(.timeout))
            #expect(await next(&events) == .cancelled)
            #expect(await events.next() == nil)
            h.ringer.stopGate.open()
            #expect(await h.time.armed() == .distantFuture, "the wake is over and the loop asleep")
            #expect(h.ringer.stops == 1)
            _ = try await h.engine.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
            let trailing = await collect(&global, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 1)), of: "marker")
            #expect(trailing.filter { $0.id == id }.map(\.event)
                == [.scheduled(ticket.delivery), .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)),
                    .ringing(occurrence: 1), .stopped(.timeout), .cancelled])
            #expect(await h.engine.tickets.map(\.id) == ["marker"])
        }
        try await withHarness { h in
            let id: AlarmID = "stopped-twice"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close()
            let stopping = Task { await h.engine.stop(id) }
            await h.ringer.stopGate.awaitParked()
            await h.engine.cancel(id)
            #expect(await next(&events) == .stopped(.host), "the stop's, before it waited for the ringer")
            #expect(await next(&events) == .cancelled)
            h.ringer.stopGate.open()
            await stopping.value
            #expect(await events.next() == nil && h.ringer.stops == 1)
            #expect(await h.engine.tickets.isEmpty)
        }
    }

    @Test func cancelWhileARecurringStopOrACancelIsUnderWay() async throws {
        try await withHarness { h in
            let id: AlarmID = "recurring"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.every(id, .minutes(1)).occurrences(3).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close()
            let stopping = Task { await h.engine.stop(id) }
            await h.ringer.stopGate.awaitParked()
            await h.engine.cancel(id)
            #expect(await next(&events) == .stopped(.host), "the stop's, before it waited for the ringer")
            #expect(await next(&events) == .cancelled)
            h.ringer.stopGate.open()
            await stopping.value
            #expect(await events.next() == nil && h.ringer.stops == 1)
            #expect(await h.engine.tickets.isEmpty && h.notifications.pending.isEmpty)
        }
        try await withHarness { h in
            let id: AlarmID = "twice"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close()
            let cancelling = Task { await h.engine.cancel(id) }
            await h.ringer.stopGate.awaitParked()
            await h.engine.cancel(id)
            #expect(await next(&events) == .stopped(.host), "the first cancel's, before it waited for the ringer")
            #expect(await next(&events) == .cancelled)
            h.ringer.stopGate.open()
            await cancelling.value
            #expect(await events.next() == nil && h.ringer.stops == 1)
            #expect(await h.engine.tickets.isEmpty)
        }
    }

    @Test func cancelWhileAnActivityIsRequestedEndsTheOrphan() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", b: AlarmID = "b"
            await h.engine.setForeground(false)
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(b, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            h.activities.requestGate.close()
            let reconciling = Task { await h.engine.reconcile() }
            await h.activities.requestGate.awaitParked()
            await h.engine.cancel(a)
            await h.engine.cancel(b)
            h.activities.requestGate.open()
            await reconciling.value
            #expect(h.activities.requests.map(\.alarm.id) == [a])
            #expect(h.activities.ends == [.init(id: "activity-1", phase: nil, dismissAfter: nil)])
            #expect(await h.engine.tickets.isEmpty && h.activities.active.isEmpty)
        }
        try await withHarness { h in
            let id: AlarmID = "placing"
            h.activities.requestGate.close()
            let scheduling = Task { try await h.engine.schedule(.countdown(id, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false) }
            await h.activities.requestGate.awaitParked()
            await h.engine.cancel(id)
            h.activities.requestGate.open()
            let ticket = try await scheduling.value
            #expect(ticket.id == id && ticket.liveActivityID == nil && ticket.delivery.rung == .notification)
            #expect(h.activities.ends.map(\.id) == ["activity-1"] && h.notifications.pending.isEmpty)
            #expect(await h.engine.tickets.isEmpty)
        }
    }

    @Test func cancelWhileRequestsAreAddedRemovesThem() async throws {
        try await withHarness { h in
            let p: AlarmID = "p", q: AlarmID = "q"
            _ = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(6), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.every(q, .seconds(45)).occurrences(6), keepAlive: false, criticalAlerts: false)
            h.notifications.drop(["ztron.p.3.0", "ztron.q.2.0"])
            h.notifications.addGate.close(parking: 1)
            let reconciling = Task { await h.engine.reconcile() }
            await h.notifications.addGate.awaitParked()
            await h.engine.cancel(p)
            await h.engine.cancel(q)
            h.notifications.addGate.open()
            await reconciling.value
            #expect(h.notifications.pending.isEmpty)
            #expect(h.notifications.removals.last == ["ztron.p.3.0"])
            #expect(await h.engine.tickets.isEmpty)
        }
    }

    @Test func cancelWhileAnotherDueAlarmFiresSkipsIt() async throws {
        try await withHarness { h in
            let first: AlarmID = "first", second: AlarmID = "second"
            var events = await h.engine.events(of: second).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(first, .minutes(1)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(second, .minutes(1)), keepAlive: false, criticalAlerts: false)
            h.notifications.pendingGate.close(parking: 1)
            h.time.advance(by: 60)
            await h.notifications.pendingGate.awaitParked()
            await h.engine.cancel(second)
            #expect(await next(&events) == .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 1)))
            #expect(await next(&events) == .cancelled)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.t0.addingTimeInterval(62), "asleep until the chime's sound ends")
            #expect(h.ringer.rings.count == 1)
            #expect(await h.engine.tickets.map(\.id) == [first])
        }
    }

    @Test func cancelWhileTheUserRemovedAlarmStopsRinging() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", b: AlarmID = "b"
            var events = await h.engine.events(of: a).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(b, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.clock.forget(a)
            h.clock.forget(b)
            h.ringer.stopGate.close()
            let reconciling = Task { await h.engine.reconcile() }
            await h.ringer.stopGate.awaitParked()
            await h.engine.cancel(a)
            await h.engine.cancel(b)
            h.ringer.stopGate.open()
            await reconciling.value
            #expect(await next(&events) == .stopped(.user), "step (4)'s, before it waited for the ringer")
            #expect(await next(&events) == .cancelled)
            #expect(await events.next() == nil)
            #expect(await h.engine.tickets.isEmpty && h.ringer.stops == 1)
        }
    }

    @Test func cancelWhileACompletedActivityEndsSkipsTheNext() async throws {
        let h = Harness()
        defer { h.remove() }
        await h.engine.activate()
        let a: AlarmID = "a", b: AlarmID = "b"
        _ = try await h.engine.schedule(.countdown(a, .minutes(1)).liveActivity(), keepAlive: false, criticalAlerts: false)
        _ = try await h.engine.schedule(.countdown(b, .minutes(1)), keepAlive: false, criticalAlerts: false)
        await h.engine.shutdown()
        h.time.advance(by: 120)
        let relaunched = h.relaunched()
        h.activities.endGate.close()
        let activating = Task { await relaunched.activate() }
        await h.activities.endGate.awaitParked()
        await relaunched.cancel(b)
        h.activities.endGate.open()
        await activating.value
        #expect(await relaunched.tickets.isEmpty)
        #expect(h.activities.ends.map(\.id) == ["activity-1"])
        await relaunched.shutdown()
    }

    @Test func guardsNoInterleavingReaches() async throws {
        try await withHarness { h in
            let alarm = Build.scheduled(.countdown("ghost", .minutes(1)))
            await h.engine.fire(alarm, occurrence: alarm.occurrences[0])
            await h.engine.afterRing(id: "ghost", fireDate: Self.t0)
            await h.engine.endRing(source: .timeout)
            await h.engine.showNextOccurrence(of: alarm.marking(fired: alarm.occurrences[0]))
            await h.engine.requestActivity(of: "ghost", announcing: true)
            #expect(h.log.matching("ringer").isEmpty && h.log.matching("activities.update").isEmpty)
            #expect(await h.engine.tickets.isEmpty)
        }
    }
}
