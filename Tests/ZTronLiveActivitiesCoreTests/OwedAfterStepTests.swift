import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The after-fire step of an alarm whose missed occurrences a refresh reported (the sixth P10 review): the step a fire
/// runs once its ring ended or when it rang nothing (`Engine.afterRing`: a finished alarm completes, its activity
/// `finished` for 15 min; a recurring one shows its next occurrence). A report is half of a fire; the fire loop runs
/// the other half at the end of its wake, once per reported alarm, unless the alarm's ring, its alert's stop or a fire
/// of it still to come runs it anyway, or the fire that reported it already did.
///
/// The tests let a late wake (or a relaunch) report, read the events once the loop is asleep again
/// (`FakeTimeSource.armed()`), and end with a terminal event, so a regression fails them instead of hanging.
@Suite struct OwedAfterStepTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)
    static let saturday = Fixtures.date(2026, 3, 28, 9, 5, in: Fixtures.rome)

    private static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// One late wake: the top-up of `a`'s late fire reports `p`'s occurrences 1 and 2 (beyond the chime's window), and
    /// occurrence 3, still inside it, rings. `p` has no activity and is not finished: the report adds no other event.
    @Test func aReportedAlarmThatIsNotCompleteGetsNoOtherEvent() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(4), keepAlive: false,
                                                     criticalAlerts: false)
            h.time.advance(to: Self.at(100))
            #expect(await h.time.armed() == Self.at(120), "asleep until occurrence 4")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .fired(occurrence: 1, at: Self.at(30)),
                    .fired(occurrence: 2, at: Self.at(60)), .fired(occurrence: 3, at: Self.at(90)),
                    .ringing(occurrence: 3)])
        }
    }

    /// One late wake: the top-up of `a`'s late fire reports all three occurrences of the bounded `p` (the review's
    /// trace). The loop completes `p` at the end of the wake, as its late fire of the last one would have:
    /// `.completed`, its activity `finished` at the last occurrence for 15 min, and nothing left registered.
    @Test func aLateWakeCompletesTheAlarmsItsTopUpReported() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            let chime = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(3).liveActivity(),
                                                     keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Self.at(100))
            #expect(await h.time.armed() == .distantFuture, "nothing left to fire")
            #expect(await h.engine.ticket(p) == nil, "completed, not left registered with no next fire")
            #expect(h.activities.ends == [.init(id: "activity-1", phase: .finished(at: Self.at(30)),
                                                dismissAfter: Self.at(930))])
            // A no-op once `p` completed; were it still registered, this ends its stream instead of a hang.
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 1, at: Self.at(10)), .fired(occurrence: 2, at: Self.at(20)),
                    .fired(occurrence: 3, at: Self.at(30)), .liveActivity(.ended)])
            #expect(await collect(&aEvents, until: .completed)
                == [.scheduled(chime.delivery), .fired(occurrence: 1, at: Self.at(5))])
        }
    }

    /// The loop wakes at 09:01 for the chime `a` and the process stays suspended in its fire until 09:10; `a`'s late
    /// after-step tops up and reports the weekly `w`'s 09:05. The loop then shows `w`'s next occurrence, as the late
    /// fire of 09:05 would have: its activity counts down to next Friday, not to 09:05 ("Time's up", §8.6).
    @Test func aReportedWeeklyAlarmShowsItsNextOccurrence() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(60)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped()
                .liveActivity(), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(60))
            h.time.advance(to: Self.at(600))
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 6, at: Self.friday), .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase) == [.counting(start: Self.t0, fire: Self.nextFriday)])
        }
    }

    /// T1-c: `a`'s late top-up reports `p`'s occurrence 1 (35 s late) while occurrence 2 (15 s late) rings in the
    /// same wake. The report leaves `p` to its ring: the ring's own end shows occurrence 3, and nothing comes between
    /// the ringing update and that one.
    @Test func aReportedAlarmThatRingsInTheSameWakeIsLeftToItsRing() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(20)).occurrences(3).liveActivity(),
                                                     keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Self.at(55))
            #expect(await h.time.armed() == Self.at(60), "asleep until occurrence 3")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 1, at: Self.at(20)), .fired(occurrence: 2, at: Self.at(40)),
                    .liveActivity(.updated), .ringing(occurrence: 2), .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase)
                == [.ringing(since: Self.at(40)), .waiting(next: Self.at(60), interval: .seconds(20), occurrence: 3,
                                                          total: 3)])
        }
    }

    /// The loop wakes on Friday at 09:01 and the process stays suspended in the top-up of `a`'s late fire until
    /// Saturday 09:06. The next top-up reports the weekly `w`'s Friday, while Saturday's 09:05 is still due: the
    /// report leaves `w` to that fire, so its activity never shows the already-past Saturday as the next occurrence.
    @Test func aReportedAlarmWithAnOccurrenceStillDueIsLeftToItsFire() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", x: AlarmID = "x", w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday, .saturday)
                .ringsUntilStopped().liveActivity(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(x, .minutes(1)), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(60))
            h.time.advance(to: Self.saturday.addingTimeInterval(60))
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.saturday.addingTimeInterval(120), "asleep until Saturday's timeout")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 6, at: Self.friday), .fired(occurrence: 7, at: Self.saturday),
                    .liveActivity(.updated), .ringing(occurrence: 7), .stopped(.host), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase) == [.ringing(since: Self.saturday)])
        }
    }

    /// The same suspension on the private clock (rung B), which rings the weekly `w` on Saturday at 09:05: its alert
    /// reports that ring while the loop is parked, and the next top-up reports `w`'s Friday. The report leaves `w` to
    /// the stop that ends the system's ring: no update while the system still rings, then the stop's one update, which
    /// counts down to next Friday.
    @Test func aReportedAlarmWhoseAlertStillRingsIsLeftToItsStop() async throws {
        try await withHarness { h in
            h.clock.set(rung: .privateClock, authorization: .unavailable)
            let a: AlarmID = "a", x: AlarmID = "x", w: AlarmID = "w", m: AlarmID = "m"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday, .saturday)
                .ringsUntilStopped().liveActivity(), keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == .privateClock && weekly.liveActivityID == "activity-1")
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(x, .minutes(1)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(60))
            h.time.advance(to: Self.saturday.addingTimeInterval(60))
            await h.send(.alerting(w), thenRemoving: m)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
            #expect(h.activities.updates.isEmpty, "nothing moves the activity while the system rings")
            await h.engine.stop(w)
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 7, at: Self.saturday), .ringing(occurrence: 7),
                    .fired(occurrence: 6, at: Self.friday), .stopped(.host), .liveActivity(.updated),
                    .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase) == [.counting(start: Self.t0, fire: Self.nextFriday)])
        }
    }

    /// The loop wakes on Saturday at 09:10 for the weekly `w`'s Friday and Saturday occurrences: the late fire of
    /// Friday's reports Saturday's (beyond its window) and runs its own after-step, which shows next Friday. That one
    /// step serves the report too: one update.
    @Test func aLateFireReportingItsOwnLaterMissShowsTheNextOccurrenceOnce() async throws {
        try await withHarness { h in
            let w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday, .saturday)
                .ringsUntilStopped().liveActivity(), keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Self.saturday.addingTimeInterval(300))
            #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 6, at: Self.friday), .fired(occurrence: 7, at: Self.saturday),
                    .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase) == [.counting(start: Self.t0, fire: Self.nextFriday)])
        }
    }

    /// A relaunch whose reconciliation reports a weekly clock alarm's missed ring (rung A or B, beyond its window while
    /// the app was dead) adds no other event to an alarm without an activity, and the loop sleeps until its next fire.
    @Test(arguments: [DeliveryRung.alarmKit, .privateClock])
    func aRelaunchThatReportsAMissedClockRingAddsNoEvent(rung: DeliveryRung) async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: rung, authorization: rung == .alarmKit ? .authorized : .unavailable)
        await h.engine.activate()
        let w: AlarmID = "w"
        let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                 keepAlive: false, criticalAlerts: false)
        #expect(weekly.delivery.rung == rung)
        await h.engine.shutdown()
        h.time.advance(to: Self.at(1_800))
        let relaunched = h.relaunched()
        var events = await relaunched.events(of: w).makeAsyncIterator()
        await relaunched.activate()
        #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
        await relaunched.cancel(w)
        #expect(await collect(&events, until: .cancelled) == [.fired(occurrence: 6, at: Self.friday)])
        await relaunched.shutdown()
    }

    /// The same relaunch on the private clock rung B, the weekly alarm holding a Live Activity (on A the system owns
    /// it): the report made by the reconciliation that runs before the loop starts gets its after-step at once, from
    /// the loop's first wake, and the activity counts down to next Friday instead of the missed 09:05.
    @Test func aRelaunchThatReportsAMissedClockRingShowsTheNextOccurrence() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .privateClock, authorization: .unavailable)
        await h.engine.activate()
        let w: AlarmID = "w"
        let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped()
            .liveActivity(), keepAlive: false, criticalAlerts: false)
        #expect(weekly.delivery.rung == .privateClock && weekly.liveActivityID == "activity-1")
        await h.engine.shutdown()
        h.time.advance(to: Self.at(1_800))
        let relaunched = h.relaunched()
        var events = await relaunched.events(of: w).makeAsyncIterator()
        await relaunched.activate()
        #expect(await h.time.armed() == Self.nextFriday, "asleep until next Friday")
        await relaunched.cancel(w)
        #expect(await collect(&events, until: .cancelled)
            == [.fired(occurrence: 6, at: Self.friday), .liveActivity(.updated), .liveActivity(.ended)])
        #expect(h.activities.updates.map(\.phase) == [.counting(start: Self.t0, fire: Self.nextFriday)])
        await relaunched.shutdown()
    }
}
