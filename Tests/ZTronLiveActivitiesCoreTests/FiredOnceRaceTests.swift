import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// I-6 where the fire loop's due list, read before the loop suspends, meets another path that fires, stops, refreshes
/// or replaces the alarm meanwhile (the second, fourth, fifth and sixth P10 reviews): every path records what it fires
/// in the list's fired log (`Scheduler.FiredLog`, started anew at each wake); the loop fires an entry only for the
/// alarm's current generation and only when no path fired it; a refresh never makes a fired occurrence unfired; a
/// top-up's write-back keeps the marks made while it waited; a top-up refreshes at the current time, however long the
/// wake was suspended, and the loop's top-ups (a stop's and a cancel's too, once the loop runs) report the missed
/// occurrences their refresh drops, on every rung, while a reconciliation reports a C or D one only by its delivery.
///
/// The engine tests park the loop in the top-up of a first fire, of a chime `a` dated before the alarm under test (one
/// variant parks it in the ringer's start instead): its occurrences are then in the loop's due list and not fired yet.
/// While the loop is parked they wait only on events that an already-awaited call emitted, or on terminal events, and
/// they read the rest once the loop is asleep again (`FakeTimeSource.armed()`), so a regression fails them instead of
/// hanging. The early-alert test parks nothing.
@Suite struct FiredOnceRaceTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)
    static let saturday = Fixtures.date(2026, 3, 28, 9, 5, in: Fixtures.rome)
    static let sunday = Fixtures.date(2026, 3, 29, 9, 5, in: Fixtures.rome)
    static let nextSaturday = Fixtures.date(2026, 4, 4, 9, 5, in: Fixtures.rome)

    private static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// The occurrences `range` of `p` (every 10 s from t0) as `.fired` events.
    private static func fired(_ range: ClosedRange<Int>) -> [AlarmEvent] {
        range.map { AlarmEvent.fired(occurrence: $0, at: at(10 * Double($0))) }
    }

    /// The loop's first fire (`a`, late) tops up: its refresh reports `p`'s missed occurrence 1 (35 s late, unfired)
    /// before it drops it, as the loop's own late fire of that entry would have; a stop then counts occurrences 2 … 4.
    /// Each fires once: the loop's entries for 1 … 4 find them in the fired log. (S2, an entry a refresh dropped
    /// unfired that still fires after a stop counted later ones, is `aDroppedEntryFiresLateByTheCurrentTime`.)
    @Test func aLateWakesTopUpReportsAMissedEntryBeforeAStopCountsLaterOnes() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(8), keepAlive: false,
                                                     criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(45))
            await h.engine.stop(p)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.at(50), "the loop is asleep until occurrence 5")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery)] + Self.fired(1 ... 4) + [.stopped(.host)])
            #expect(h.ringer.rings.isEmpty)
        }
    }

    /// S2: an entry a refresh dropped unfired fires late by the current time, not by the stale `now` of the wake that
    /// listed it. The loop wakes at t0+15 with occurrence 1 of `p` (t0+10) in its list and waits in the top-up of
    /// `a`'s fire; at t0+50 a reconciliation's refresh drops occurrence 1, 40 s late (it reports a missed C or D
    /// occurrence only through its delivered notification, and none was delivered), and the user's stop counts
    /// occurrences 2 … 5. The loop then fires occurrence 1 once, `.fired` only: 5 s late at the wake's `now`, it is
    /// 40 s late now, and rung E never rings it after the stop. Nor does it ring `a`, 45 s late by the time its fire
    /// resumes (§6.1).
    @Test func aDroppedEntryFiresLateByTheCurrentTime() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(8), keepAlive: false,
                                                     criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(15))
            h.time.advance(to: Self.at(50))
            await h.engine.reconcile()
            await h.engine.stop(p, by: .user)
            h.notifications.pendingGate.open()
            // `a` completes as a late fire, unrung, before occurrence 1's fire. Its top-up read `now` at t0+15: had
            // that top-up made occurrences 2 … 5 unfired again, the loop would wake again at once, never asleep.
            await collect(&aEvents, until: .completed)
            try #require(await h.engine.ticket(p)?.nextFireDate == Self.at(60), "occurrences 2 … 5 stay fired")
            #expect(await h.time.armed() == Self.at(60), "the loop is asleep until occurrence 6")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery)] + Self.fired(2 ... 5) + [.stopped(.user)] + Self.fired(1 ... 1))
            #expect(h.ringer.rings.isEmpty, "nothing rang in process")
        }
    }

    /// S1: the loop's first top-up (of `a`'s late fire, which reported `p`'s missed occurrence 1) waits in the
    /// system's `add` for `p`'s new look-ahead request while a stop counts occurrences 2 … 4. The top-up then writes
    /// the identifiers it was granted into `p` as it is now: the stop's marks stay, the ticket's next fire is
    /// occurrence 5, and the loop goes back to sleep until then.
    @Test func aStopDuringATopUpsAddKeepsItsMarks() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)), keepAlive: false, criticalAlerts: false)
            h.notifications.addGate.close(parking: 1)
            h.time.advance(to: Self.at(45))
            await h.notifications.addGate.awaitParked()
            #expect(h.log.matching("notifications.add").last == "notifications.add([\"ztron.p.25.0\"])")
            await h.engine.stop(p)
            h.notifications.addGate.open()
            await collect(&aEvents, until: .completed)
            // Without the marks the loop would wake again at once for occurrences 2 … 4: never asleep.
            try #require(await h.engine.ticket(p)?.occurrences.first == Self.at(50),
                         "the write-back kept the stop's marks")
            #expect(await h.time.armed() == Self.at(50), "the loop is asleep until occurrence 5")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery)] + Self.fired(1 ... 4) + [.stopped(.host)])
            #expect(h.ringer.rings.isEmpty)
        }
    }

    /// S1: `p` is replaced (scheduled again under its id) while the loop's first top-up, which reported the old `p`'s
    /// missed occurrence 1, waits in the system's `add` for the old `p`'s new request. The top-up then removes only the
    /// request it just added and writes nothing: the new `p` keeps its own occurrences and requests, the first of which
    /// has the identifier of a request the old plan no longer wanted, and no removal touches it.
    @Test func aReplacementDuringATopUpsAddKeepsTheNewAlarm() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let old = try await h.engine.schedule(.every(p, .seconds(10)), keepAlive: false, criticalAlerts: false)
            h.notifications.addGate.close(parking: 1)
            h.time.advance(to: Self.at(45))
            await h.notifications.addGate.awaitParked()
            let new = try await h.engine.schedule(.every(p, .seconds(10)), keepAlive: false, criticalAlerts: false)
            let removalsBefore = h.notifications.removals.count
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(old.delivery), .fired(occurrence: 1, at: Self.at(10))])
            #expect(await next(&events) == .scheduled(new.delivery))
            h.notifications.addGate.open()
            await collect(&aEvents, until: .completed)
            try #require(await h.engine.ticket(p)?.occurrences.first == Self.at(55), "the new alarm's own occurrences")
            #expect(h.notifications.spec("ztron.p.1.0")?.trigger == .at(Self.at(55)), "the new alarm's own request")
            // Read in the log of removals: the next top-up, which may already be running, adds a lost request again.
            #expect(!h.notifications.removals.dropFirst(removalsBefore).joined().contains("ztron.p.1.0"),
                    "no removal touched the new alarm's request")
            #expect(!h.notifications.pending.contains("ztron.p.25.0"), "the old alarm's request is gone")
            #expect(await h.time.armed() == Self.at(55), "the loop is asleep until the new occurrence 1")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled) == [])
        }
    }

    /// A refresh never makes a fired occurrence unfired, not even at a `now` before the occurrence's date: with the
    /// fired log started anew at every wake, that rule is what keeps the loop from firing it a second time. Top-ups
    /// refresh at the current time, but an alert (or a delivery) up to `Reconciler.deliverySlack` early fires an
    /// occurrence dated after it: AlarmKit alerts the weekly `w` half a second before 09:05 and a reconciliation
    /// refreshes right then. The occurrence stays fired, so at 09:05 the loop has nothing to fire and sleeps until next
    /// Friday, instead of firing it again (or waking again and again for it).
    @Test func aRefreshAtAnEarlierNowNeverUndoesAFire() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let w: AlarmID = "w", m: AlarmID = "m"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Self.friday.addingTimeInterval(-0.5))
            await h.send(.alerting(w), thenRemoving: m)
            await h.engine.reconcile()
            h.time.advance(to: Self.friday)
            #expect(await h.time.armed() == Self.nextFriday, "nothing left to fire this Friday")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .ringing(occurrence: 6)])
            #expect(h.ringer.rings.isEmpty)
        }
    }

    /// A fire that resumes after a long process suspension tops up at the current time, not at its wake's `now`. The
    /// loop wakes on Friday and the process stays suspended in the top-up of `a`'s late fire (or, `a` on time, in its
    /// ringer's start) until Sunday 09:06. Meanwhile AlarmKit rang the weekly `w` on Saturday and on Sunday, and the
    /// Sunday alert reported the later ring. The next top-up (after `a`'s late fire, or in `x`'s fire) reports
    /// Saturday's ring as fired; at the wake's Friday `now` it saw Saturday ahead and dropped it, unreported, below the
    /// Sunday tombstone.
    @Test(arguments: [false, true]) func aTopUpAfterALongSuspensionReportsTheMissedRing(inRinger: Bool) async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", x: AlarmID = "x", w: AlarmID = "w", m: AlarmID = "m"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(inRinger ? 60 : 5)), keepAlive: false,
                                            criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(x, .minutes(1)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.saturday, .sunday)
                .ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            let gate = inRinger ? h.ringer.ringGate : h.notifications.pendingGate
            gate.close(parking: 1)
            h.time.advance(to: Self.at(60))
            await gate.awaitParked()
            h.time.advance(to: Self.sunday.addingTimeInterval(60))
            await h.send(.alerting(w), thenRemoving: m)
            gate.open()
            #expect(await h.time.armed() == Self.nextSaturday, "asleep until next Saturday")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 1, at: Self.sunday), .ringing(occurrence: 1),
                    .fired(occurrence: 7, at: Self.saturday)])
        }
    }

    /// The fired log belongs to the due list it guards, however long the wake is suspended. The loop wakes at t0+15
    /// with occurrence 1 of `p` in its list and waits in the top-up of `a`'s fire; a stop counts occurrence 1. The
    /// process stays suspended for 25 h, then a second stop counts the 24 occurrences of the look-ahead, and its
    /// refresh drops occurrence 1 below the newest. The loop's entry still finds its record, so occurrence 1 never
    /// fires twice (a log pruned by age, a day after the record, had let it fire again).
    @Test func aWakeSuspendedForADayNeverFiresAnOccurrenceTwice() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(15))
            await h.engine.stop(p)
            h.time.advance(to: Self.at(90_000))
            await h.engine.stop(p)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.at(90_010), "asleep until the next occurrence")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery)] + Self.fired(1 ... 1) + [.stopped(.host)] + Self.fired(2 ... 25)
                    + [.stopped(.host)])
        }
    }

    /// S6: `k` is replaced (scheduled again under its id) while the loop, with `k`'s due occurrence in its list, waits
    /// in the top-up of `a`'s fire. That entry belongs to the old generation: it fires nothing on the new alarm, which
    /// fires once, at its own date.
    @Test func aStaleEntryNeverFiresOnTheAlarmThatReplacedIt() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", k: AlarmID = "k"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)), keepAlive: false, criticalAlerts: false)
            let old = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(300))
            let new = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            h.notifications.pendingGate.open()
            await collect(&aEvents, until: .ringing(occurrence: 1))
            h.time.advance(to: Self.at(600))
            #expect(await collect(&events, until: .ringing(occurrence: 1))
                == [.scheduled(old.delivery), .cancelled, .scheduled(new.delivery),
                    .fired(occurrence: 1, at: Self.at(600))])
            #expect(h.ringer.rings.count == 2, "the chime, then the new alarm at its date")
        }
    }

    /// The pure parts: the fired log (keys by generation, number and date, all kept until the loop starts a new log),
    /// the merge a top-up writes back after its add, and a refresh around a fired occurrence after `now`.
    @Test func theFiredLogTheMergeAndTheRefreshArePrecise() {
        let p = Build.scheduled(.every("p", .seconds(10)).occurrences(4))
        let first = p.occurrences[0], second = p.occurrences[1], third = p.occurrences[2]
        var log = Scheduler.FiredLog()
        log.record(first, of: p)
        log.record(second, of: p)
        #expect(log.contains(first, of: p) && log.contains(second, of: p) && !log.contains(third, of: p))
        let later = Build.scheduled(.every("p", .seconds(10)).occurrences(4), at: Self.at(1))
        #expect(!log.contains(first, of: later), "another generation of the id")
        #expect(!log.contains(Build.occurrence(first.date, 2), of: p))
        log.record(third, of: p)
        #expect(log.contains(first, of: p) && log.contains(third, of: p))
        #expect(!Scheduler.FiredLog().contains(first, of: p), "a new log holds nothing")

        let current = p.with(occurrences: [Build.occurrence(first.date, 1, ["ztron.p.1.0"], fired: true),
                                           Build.occurrence(second.date, 2), Build.occurrence(third.date, 3, ["x"])])
        let assigned = [Build.occurrence(first.date, 1, ["ztron.p.1.0", "y"]),
                        Build.occurrence(second.date, 2, ["ztron.p.2.0"])]
        #expect(current.granting(identifiersOf: assigned).occurrences
            == [current.occurrences[0], Build.occurrence(second.date, 2, ["ztron.p.2.0"]), current.occurrences[2]])

        let weekly = Build.scheduled(.at("w", hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(), rung: .alarmKit)
        let friday = weekly.occurrences[0], nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)
        let early = Materializer.refreshed(weekly.marking(fired: friday), after: friday.date.addingTimeInterval(-0.5),
                                           calendar: Fixtures.rome)
        #expect(early.map(\.date) == [friday.date, nextFriday] && early.map(\.fired) == [true, false])
        // A delivery 0.5 s early fired occurrence 2 while occurrence 1 is still due: soonest first (I-4).
        let ahead = Materializer.refreshed(p.marking(fired: second), after: second.date.addingTimeInterval(-0.5),
                                           calendar: Fixtures.rome)
        #expect(ahead.map(\.index) == [1, 2, 3, 4] && ahead.map(\.fired) == [false, true, false, false])
    }
}
