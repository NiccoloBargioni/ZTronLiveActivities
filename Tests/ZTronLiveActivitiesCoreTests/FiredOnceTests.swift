import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// I-6 (exactly one `.fired` per occurrence, one `.stopped` per stop) where a stop, the clock's alert and the fire loop
/// meet, found by the P10 review: a stop of an occurrence that came due before the engine fired it, a fire loop whose
/// due list was read before it suspended, and a weekly occurrence marked by its weekday number alone.
///
/// Each engine test parks the fire loop inside the fire of a chime `a` due at the same instant as the alarms under
/// test (ids sort after `a`, so `a` fires first): those alarms are then due and in the loop's due list but not fired
/// yet, as when they rang on the system while the engine did not run.
@Suite struct FiredOnceTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)

    /// The review's case: AlarmKit rang a one-shot and a weekly alarm while the app was not running them; the user's
    /// Stop (the Stop intent) counts each due occurrence as fired (`.fired` at its date, then `.stopped(.user)`); the
    /// loop, resuming with both in its due list, neither fires them again nor rings rung E after the Stop.
    @Test func aStopBeforeTheEngineFiredCountsTheDueOccurrenceAsFired() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", k: AlarmID = "k", w: AlarmID = "w"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var kEvents = await h.engine.events(of: k).makeAsyncIterator()
            var wEvents = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let one = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            #expect(one.delivery.rung == .alarmKit && weekly.delivery.rung == .alarmKit)
            await h.parkTheLoop(at: Self.friday)
            await h.engine.stop(k, by: .user)
            await h.engine.stop(w, by: .user)
            #expect(h.clock.cancelled == [k] && h.clock.stopped == [w])
            #expect(await h.engine.ticket(w)?.nextFireDate == Self.nextFriday, "this week's Friday counts as fired")
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            await h.engine.cancel(w)
            #expect(await collect(&kEvents, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.friday), .stopped(.user)])
            #expect(await collect(&wEvents, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .stopped(.user)])
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// A stop counts every due occurrence once (here two of a periodic alarm on rung D) and emits one `.stopped`. The
    /// stop's refresh keeps the later one as the tombstone and drops the earlier: the loop's stale due list holds both,
    /// and neither fires again.
    @Test func aStopCountsEveryDueOccurrenceOnceAgainstTheLoopsDueList() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(10)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(3), keepAlive: false,
                                                     criticalAlerts: false)
            await h.parkTheLoop(at: Self.t0.addingTimeInterval(25))
            await h.engine.stop(p)
            #expect(h.notifications.removals.last == ["ztron.p.1.0", "ztron.p.2.0"])
            #expect(await h.engine.ticket(p)?.occurrences == [Self.t0.addingTimeInterval(30)])
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            await h.engine.cancel(p)
            let fired = [AlarmEvent.fired(occurrence: 1, at: Self.t0.addingTimeInterval(10)),
                         .fired(occurrence: 2, at: Self.t0.addingTimeInterval(20))]
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery)] + fired + [.stopped(.host)])
            #expect(h.ringer.rings.count == 1)
        }
    }

    /// Without a stop or an alert, a loop that wakes late still fires every occurrence of its due list once: the first
    /// late fire's top-up reports the next one (late beyond its window) before its refresh drops it, so the loop's own
    /// entry for it finds it fired; the third, still inside its window, rings (§6.1).
    @Test func aLateWakeStillFiresEveryDueOccurrenceOnce() async throws {
        try await withHarness { h in
            let p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(4), keepAlive: false,
                                                     criticalAlerts: false)
            h.time.advance(by: 100)
            let fired = (1 ... 3).map { k in
                AlarmEvent.fired(occurrence: k, at: Self.t0.addingTimeInterval(30 * Double(k)))
            }
            #expect(await collect(&events, until: .ringing(occurrence: 3)) == [.scheduled(ticket.delivery)] + fired)
            #expect(h.ringer.rings.count == 1)
        }
    }

    /// I-6 for a weekly alarm whose list holds this week's due Friday and next week's Friday, both weekday 6: here the
    /// top-up of another fire at the same instant refreshed it before AlarmKit's alert arrived. The alert marks this
    /// week's occurrence alone (next week's stays the next fire), and the loop does not fire it a second time.
    @Test func anAlertMarksThisWeeksOccurrenceAlone() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", w: AlarmID = "w", m: AlarmID = "m"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            #expect(await h.engine.ticket(w)?.occurrences == [Self.friday, Self.nextFriday])
            await h.send(.alerting(w), thenRemoving: m)
            #expect(await h.engine.ticket(w)?.nextFireDate == Self.nextFriday, "next week's Friday has not fired")
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .fired(occurrence: 6, at: Self.friday), .ringing(occurrence: 6)])
            #expect(h.ringer.rings.count == 1, "only the chime rang in process")
        }
    }

    /// The pure parts: marking by number and date, the due, missed and past occurrences around the lateness window,
    /// and what the loop still fires from a due list read before it suspended (`Scheduler.stillDue`).
    @Test func markingAndTheDueListArePrecise() {
        let weekly = Build.scheduled(.at("w", hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(), rung: .alarmKit)
        let friday = weekly.occurrences[0], nextFriday = Build.occurrence(Self.nextFriday, 6)
        #expect(friday == Build.occurrence(Self.friday, 6) && friday.isSame(as: friday))
        #expect(!friday.isSame(as: nextFriday) && !friday.isSame(as: Build.occurrence(Self.friday, 2)))
        let both = weekly.with(occurrences: [friday, nextFriday])
        let marked = both.marking(fired: friday)
        #expect(marked.occurrences.map(\.fired) == [true, false] && marked.nextOccurrence == nextFriday)
        // `ringsUntilStopped()`: a 2 min window.
        let inside = Self.friday.addingTimeInterval(120), beyond = Self.friday.addingTimeInterval(121)
        #expect(both.dueOccurrences(at: Self.t0).isEmpty && both.missedOccurrences(at: Self.t0).isEmpty)
        #expect(both.dueOccurrences(at: inside) == [friday] && both.missedOccurrences(at: inside).isEmpty)
        #expect(both.dueOccurrences(at: beyond).isEmpty && both.missedOccurrences(at: beyond) == [friday])
        #expect(both.unfiredOccurrences(through: beyond) == [friday])
        #expect(both.unfiredOccurrences(through: Self.t0).isEmpty)
        #expect(marked.dueOccurrences(at: inside).isEmpty && marked.unfiredOccurrences(through: beyond).isEmpty)
        #expect(marked.missedOccurrences(at: .distantFuture) == [nextFriday])
        let none = Scheduler.FiredLog()
        #expect(Scheduler.stillDue(friday, of: weekly, in: both, log: none))
        #expect(!Scheduler.stillDue(friday, of: weekly, in: marked, log: none))
        let dropped = weekly.with(occurrences: [nextFriday])
        #expect(Scheduler.stillDue(friday, of: weekly, in: dropped, log: none), "dropped unfired: it fires late")
        // S2: a later occurrence fired meanwhile says nothing about this one; only the log does.
        #expect(Scheduler.stillDue(friday, of: weekly, in: dropped.marking(fired: nextFriday), log: none))
        var log = Scheduler.FiredLog()
        log.record(friday, of: weekly)
        #expect(!Scheduler.stillDue(friday, of: weekly, in: dropped, log: log), "fired meanwhile, then dropped")
        #expect(!Scheduler.stillDue(friday, of: weekly, in: both, log: log), "fired meanwhile, still listed")
        // S6: the same id scheduled again meanwhile is another generation.
        let replaced = Build.scheduled(.at("w", hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                       rung: .alarmKit, at: Self.t0.addingTimeInterval(1))
        #expect(replaced.occurrences == [friday] && !Scheduler.stillDue(friday, of: weekly, in: replaced, log: none))
        #expect(Scheduler.stillDue(friday, of: replaced, in: replaced, log: log), "the log names the old generation")
    }
}
