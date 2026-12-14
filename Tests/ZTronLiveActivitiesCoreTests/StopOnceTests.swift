import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// One `.stopped` per ring, however the ring ends (I-6, the third P10 review): the two signals of one Stop tap in
/// either order, a reconciliation while the system rings an alarm its alert reported, a stop on `.inProcessOnly`, a
/// stop after a stop, and an alert after a stop.
///
/// The first test parks the first of the two calls in the ringer's `stop`; the others park the fire loop in the top-up
/// of a chime `a` due with the alarm under test (ids sort after `a`, so `a` fires first): that alarm is then due and in
/// the loop's due list but not fired yet. While a call is parked they wait only on terminal events
/// (`Harness.send(_:thenRemoving:)` for an alert, the `.completed` of a removal from the clock), and they read the rest
/// once the loop is asleep again (`FakeTimeSource.armed()`) or the clock's updates were handled.
@Suite struct StopOnceTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)

    /// One tap on AlarmKit's Stop while rung E rings a one-shot reaches the engine twice, as the Stop intent's
    /// `stop(k, by: .user)` and as the `.removed(k)` update, in either order. The first ends the ring and emits its
    /// `.stopped(.user)` before it waits for the ringer; the second, arriving during that wait, finds nothing ringing
    /// and completes the alarm. Each comes once, in both orders, and nothing follows (read on the global stream).
    @Test(arguments: [false, true]) func oneStopTapEndsTheRingOnceInEitherOrder(removalFirst: Bool) async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let k: AlarmID = "k", m: AlarmID = "m"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            var global = await h.engine.events().makeAsyncIterator()
            let one = try await h.engine.schedule(.countdown(k, .seconds(30)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            #expect(one.delivery.rung == .alarmKit)
            h.time.advance(by: 30)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close(parking: 1)
            if removalFirst {
                h.clock.send(.removed(k))
                await h.ringer.stopGate.awaitParked()
                await h.engine.stop(k, by: .user)
            } else {
                let stopping = Task { [engine = h.engine] in await engine.stop(k, by: .user) }
                await h.ringer.stopGate.awaitParked()
                h.clock.send(.removed(k))
                await collect(&events, until: .completed)
                h.ringer.stopGate.open()
                await stopping.value
            }
            h.ringer.stopGate.open()
            // Handled after the removal of `k`: once `m` completes, every event of `k` went out.
            h.clock.send(.removed(m))
            let seen = await collect(&global, until: .completed, of: m)
            #expect(seen.filter { $0.id == k }.map(\.event)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.t0.addingTimeInterval(30)),
                    .ringing(occurrence: 1), .stopped(.user), .completed])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// A reconciliation (the user returns to the app) while AlarmKit rings a one-shot whose alert reported its fire
    /// leaves the alarm alone, as it leaves rung E's ring: the user's Stop then ends that ring with `.stopped(.user)`,
    /// and `.completed` follows. The chime `a` is periodic, so the reconciliation leaves it to the loop as well.
    @Test func reconciliationLeavesAnAlertedRingToTheStop() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", k: AlarmID = "k", m: AlarmID = "m"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.every(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let one = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            await h.send(.alerting(k), thenRemoving: m)
            await h.engine.reconcile()
            await h.engine.stop(k, by: .user)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.friday), .ringing(occurrence: 1),
                    .stopped(.user)])
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.friday.addingTimeInterval(2), "asleep until the chime's sound ends")
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// An alarm on `.inProcessOnly` (notifications denied, no clock rung) stopped while due, before the fire loop fired
    /// it: the stop counts the occurrence, `.fired` at its date, then `.stopped(.host)` and `.completed`; the loop,
    /// which holds it in its due list, neither fires it again nor rings it.
    @Test func anInProcessOnlyAlarmStoppedWhileDueNeverRings() async throws {
        try await withHarness { h in
            h.notifications.set(.nothing)
            let a: AlarmID = "a", k: AlarmID = "k"
            let due = Self.t0.addingTimeInterval(60)
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(1)), keepAlive: false, criticalAlerts: false)
            let one = try await h.engine.schedule(.countdown(k, .minutes(1)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            #expect(one.delivery.rung == .inProcessOnly)
            await h.parkTheLoop(at: due)
            await h.engine.stop(k)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: due), .stopped(.host)])
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == due.addingTimeInterval(2), "asleep until the chime's sound ends")
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// A second stop after the first counted the occurrence (a weekly alarm on rung D, stopped twice inside its window
    /// before the loop fired it) has nothing left to end: one `.fired`, one `.stopped`, and the loop fires nothing.
    @Test func aStopAfterAStopCountedTheOccurrenceAddsNothing() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == .notification)
            await h.parkTheLoop(at: Self.friday.addingTimeInterval(30))
            await h.engine.stop(w)
            await h.engine.stop(w)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .stopped(.host)])
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// AlarmKit's alert of an occurrence that the user's Stop already counted (the Stop reached the engine first) is
    /// that same ring: nothing fires, rings or is remembered, so a second Stop adds nothing either.
    @Test func anAlertAfterAStopCountedTheOccurrenceAddsNothing() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", w: AlarmID = "w", m: AlarmID = "m"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == .alarmKit)
            await h.parkTheLoop(at: Self.friday)
            await h.engine.stop(w, by: .user)
            await h.send(.alerting(w), thenRemoving: m)
            await h.engine.stop(w, by: .user)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.friday.addingTimeInterval(2), "asleep until the chime's sound ends")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .stopped(.user)])
            #expect(h.ringer.rings.count == 1 && h.clock.stopped == [w, w])
        }
    }
}
