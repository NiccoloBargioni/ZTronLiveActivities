import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// What a stop reports (I-6, the second P10 review): every occurrence dated up to now that has not fired counts as
/// fired, inside its lateness window or beyond it, and one `.stopped` ends what rang: rung E's ring, those
/// occurrences, or the system's ring an `.alerting` reported. The engine remembers that ring until a stop or a removal
/// from the clock ends it, the alarm's next in-process fire takes over, or the alarm goes; never two `.stopped` for it.
///
/// The engine tests that keep the fire loop running park it in the top-up of a chime `a` due with the alarm under test
/// (ids sort after `a`, so `a` fires first): that alarm is then due and in the loop's due list but not fired yet. While
/// the loop is parked they wait only on terminal events: an alert is known to be handled once a marker alarm removed
/// from the clock after it completed (`Harness.send(_:thenRemoving:)`).
@Suite struct StopRingTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)

    /// S3: AlarmKit rings until dismissed, past the 2 min window the engine gives itself. A Stop 3 min after the fire,
    /// which the engine never ran, still counts the ring: `.fired` at its date, then `.stopped(.user)`, for a weekly
    /// alarm (whose next fire is next week) as for a one-shot (then `.completed`). The weekly alarm is stopped first:
    /// any top-up, the one-shot's stop included, reports a weekly clock alarm's missed ring by itself (S4), `.fired`
    /// with no `.ringing`, and a stop after that has nothing left to end.
    @Test func aStopBeyondTheLatenessWindowStillCountsTheRing() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .alarmKit, authorization: .authorized)
        await h.engine.activate()
        let k: AlarmID = "k", w: AlarmID = "w"
        let one = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                              criticalAlerts: false)
        let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                 keepAlive: false, criticalAlerts: false)
        #expect(one.delivery.rung == .alarmKit && weekly.delivery.rung == .alarmKit)
        await h.engine.shutdown()
        h.time.advance(to: Self.friday.addingTimeInterval(180))
        var kEvents = await h.engine.events(of: k).makeAsyncIterator()
        var wEvents = await h.engine.events(of: w).makeAsyncIterator()
        await h.engine.stop(w, by: .user)
        await h.engine.stop(k, by: .user)
        #expect(h.clock.cancelled == [k] && h.clock.stopped == [w])
        #expect(await h.engine.ticket(w)?.nextFireDate == Self.nextFriday)
        await h.engine.cancel(w)
        #expect(await collect(&kEvents, until: .completed) == [.fired(occurrence: 1, at: Self.friday), .stopped(.user)])
        #expect(await collect(&wEvents, until: .cancelled) == [.fired(occurrence: 6, at: Self.friday), .stopped(.user)])
    }

    /// S5: AlarmKit's alert reported the fire (`.fired`, `.ringing`; rung E does not ring it). The user's Stop ends
    /// that ring with `.stopped(.user)`; a second Stop, then the alarm leaving the system, add only `.completed`.
    @Test func aStopEndsTheRingAnAlertReportedOnce() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", w: AlarmID = "w", m: AlarmID = "m"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            await h.send(.alerting(w), thenRemoving: m)
            await h.engine.stop(w, by: .user)
            await h.engine.stop(w, by: .user)
            h.clock.send(.removed(w))
            #expect(await collect(&events, until: .completed)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .ringing(occurrence: 6),
                    .stopped(.user)])
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            #expect(h.ringer.rings.count == 1 && h.clock.stopped == [w, w])
        }
    }

    /// S5: an alert nobody stopped is forgotten at the alarm's next in-process fire, which rings rung E; that ring ends
    /// on its timeout, and a host stop afterwards has nothing left to end.
    @Test func theNextFireForgetsAnAlertNobodyStopped() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", w: AlarmID = "w", m: AlarmID = "m"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday, .monday)
                .ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            await h.send(.alerting(w), thenRemoving: m)
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            let monday = Fixtures.date(2026, 3, 30, 9, 5, in: Fixtures.rome)
            h.time.advance(to: monday)
            #expect(await collect(&events, until: .ringing(occurrence: 2))
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .ringing(occurrence: 6),
                    .fired(occurrence: 2, at: monday)])
            h.time.advance(to: monday.addingTimeInterval(10))
            #expect(await next(&events) == .stopped(.timeout))
            await h.engine.stop(w)
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled) == [])
        }
    }

    /// S5: a cancel forgets the alert with the alarm, so the alarm scheduled again under its id and stopped before it
    /// fires completes with no `.stopped`.
    @Test func aCancelForgetsTheAlert() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", k: AlarmID = "k", m: AlarmID = "m"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let first = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                    criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            await h.send(.alerting(k), thenRemoving: m)
            await h.engine.cancel(k)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(first.delivery), .fired(occurrence: 1, at: Self.friday), .ringing(occurrence: 1)])
            var again = await h.engine.events(of: k).makeAsyncIterator()
            let second = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                     criticalAlerts: false)
            await h.engine.stop(k)
            #expect(await collect(&again, until: .completed) == [.scheduled(second.delivery)])
            h.notifications.pendingGate.open()
        }
    }

    /// T2: a one-shot on rung D stopped while due, before the engine fired it: `.fired`, `.stopped(.host)`,
    /// `.completed`, and every request of its burst leaves the system.
    @Test func aOneShotOnDStoppedWhileDueRemovesItsWholeBurst() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", k: AlarmID = "k"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(1)), keepAlive: false, criticalAlerts: false)
            let one = try await h.engine.schedule(.countdown(k, .minutes(1)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            let burst = (0 ..< 8).map { "ztron.k.1.\($0)" }
            #expect(one.delivery.rung == .notification && Set(h.notifications.pending).isSuperset(of: burst))
            await h.parkTheLoop(at: Self.t0.addingTimeInterval(60))
            await h.engine.stop(k)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)),
                    .stopped(.host)])
            #expect(h.notifications.removed.isSuperset(of: burst))
            #expect(!h.notifications.pending.contains { $0.hasPrefix("ztron.k.") })
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// T2: a weekly alarm on rung D stopped inside its window, before the engine fired it: `.fired`, then
    /// `.stopped(.host)`; its standing calendar trigger `ztron.w.6.0` stays pending for next week.
    @Test func aWeeklyAlarmOnDStoppedInsideItsWindowKeepsItsTrigger() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", w: AlarmID = "w"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == .notification && h.notifications.pending.contains("ztron.w.6.0"))
            await h.parkTheLoop(at: Self.friday.addingTimeInterval(30))
            await h.engine.stop(w)
            #expect(h.notifications.pending.contains("ztron.w.6.0") && !h.notifications.removed.contains("ztron.w.6.0"))
            #expect(await h.engine.ticket(w)?.nextFireDate == Self.nextFriday)
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .stopped(.host)])
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }
}
