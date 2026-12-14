import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The process suspended in the middle of a wake while the clock moves far ahead (the fifth and sixth P10 reviews).
/// The loop's own top-ups refresh at the current time and first report every missed occurrence their refresh drops, on
/// every rung, as the next wake would have fired it late; a fire suspended past its lateness window rings nothing
/// (§6.1): lateness is judged again right before and right after the ringer starts, and a ringer that started for an
/// occurrence past its window is silenced at once. Inside the window (its edge included) the fire still rings.
///
/// Each test parks the loop in a fake (a gate that parks one caller), moves the fake clock ahead, opens the gate, and
/// reads the events once the loop is asleep again (`FakeTimeSource.armed()`) and the alarm ended.
@Suite struct SuspendedWakeTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)
    static let saturday = Fixtures.date(2026, 3, 28, 9, 5, in: Fixtures.rome)
    static let sunday = Fixtures.date(2026, 3, 29, 9, 5, in: Fixtures.rome)

    /// The loop wakes on Friday and the process stays suspended in the wake, in the top-up of `a`'s late fire (or,
    /// `a` on time, in its ringer's start), until Sunday 09:06; meanwhile the weekly `w` on rung D or E came due on
    /// Saturday and on Sunday, unseen (on D the system delivered both notifications). The loop's next top-up (after
    /// `a`'s late fire either way: judged again once its ringer started, `a` is far past its window, so the ringer is
    /// silenced and `a` never reports `.ringing`) reports Saturday's occurrence, a day past its window, before its
    /// refresh drops it; the next wake fires Sunday's, still inside its window, and rings it. Each fires once: a
    /// reconciliation then finds both deliveries (on D) already reported.
    @Test(arguments: [false, true], [DeliveryRung.notification, .inProcessOnly])
    func theLoopsTopUpReportsWhatCameDueMeanwhile(inRinger: Bool, rung: DeliveryRung) async throws {
        try await withHarness { h in
            if rung == .inProcessOnly { h.notifications.set(.nothing) }
            let a: AlarmID = "a", x: AlarmID = "x", w: AlarmID = "w"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let chime = try await h.engine.schedule(.countdown(a, .seconds(inRinger ? 60 : 5)), keepAlive: false,
                                                    criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(x, .minutes(1)), keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.saturday, .sunday)
                .ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == rung)
            let gate = inRinger ? h.ringer.ringGate : h.notifications.pendingGate
            gate.close(parking: 1)
            h.time.advance(to: Self.t0.addingTimeInterval(60))
            await gate.awaitParked()
            h.time.advance(to: Self.sunday.addingTimeInterval(60))
            if rung == .notification {
                h.notifications.deliver("ztron.w.7.0", at: Self.saturday)
                h.notifications.deliver("ztron.w.1.0", at: Self.sunday)
            }
            gate.open()
            #expect(await h.time.armed() == Self.sunday.addingTimeInterval(120), "asleep until Sunday's ring times out")
            let chimeDate = Self.t0.addingTimeInterval(inRinger ? 60 : 5)
            #expect(await collect(&aEvents, until: .completed)
                == [.scheduled(chime.delivery), .fired(occurrence: 1, at: chimeDate)], "a late fire, never `.ringing`")
            await h.engine.reconcile()
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 7, at: Self.saturday),
                    .fired(occurrence: 1, at: Self.sunday), .ringing(occurrence: 1), .stopped(.host)])
        }
    }

    /// The loop fires `k` on time and the process stays suspended in the fire's top-up for an hour. Judged again at
    /// the current time before the ringer starts, the occurrence is far past its window: the fire ends as a late fire,
    /// `.fired` only, and the one-shot completes, or the weekly alarm counts down to next Friday. Rung E never rings
    /// it: no `.ringing`, no `.stopped(.timeout)`.
    @Test(arguments: [false, true]) func aFireSuspendedPastItsWindowEndsAsALateFire(weekly: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let alarm = weekly ? Alarm.at(k, hour: 9, minute: 5).weekly(.friday) : Alarm.countdown(k, .minutes(5))
            let ticket = try await h.engine.schedule(alarm.ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            h.time.advance(to: Self.friday.addingTimeInterval(3600))
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == (weekly ? Self.nextFriday : .distantFuture), "the fire is over, unrung")
            if weekly { await h.engine.cancel(k) }
            #expect(await collect(&events, until: weekly ? .cancelled : .completed)
                == [.scheduled(ticket.delivery), .fired(occurrence: weekly ? 6 : 1, at: Self.friday)])
            #expect(h.ringer.rings.isEmpty && h.ringer.stops == 0)
        }
    }

    /// The process stays suspended in the start of `k`'s ringer for a minute, or to the very edge of its 2 min
    /// window. Judged again once the ringer started, the occurrence is still on time (the window is inclusive), so
    /// `k` rings; its ring ends at its timeout, counted from the occurrence's date (at once, at the edge).
    @Test(arguments: [false, true]) func aRingerStartSuspendedInsideItsWindowStillRings(atTheEdge: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(k, .minutes(5)).ringsUntilStopped(), keepAlive: false,
                                                     criticalAlerts: false)
            h.ringer.ringGate.close(parking: 1)
            h.time.advance(to: Self.friday)
            await h.ringer.ringGate.awaitParked()
            h.time.advance(by: atTheEdge ? 120 : 60)
            h.ringer.ringGate.open()
            let timeout = Self.friday.addingTimeInterval(120)
            #expect(await h.time.armed() == (atTheEdge ? .distantFuture : timeout), "asleep until the ring times out")
            if !atTheEdge { h.time.advance(to: timeout) }
            #expect(await collect(&events, until: .completed)
                == [.scheduled(ticket.delivery), .fired(occurrence: 1, at: Self.friday), .ringing(occurrence: 1),
                    .stopped(.timeout)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// The loop fires `k` on time and the process stays suspended in the start of its ringer for an hour. Judged again
    /// once the ringer started, the occurrence is far past its window: the ringer is silenced at once and the fire
    /// ends as a late fire, `.fired` only (no ringing activity, no `.ringing`, no `.stopped(.timeout)`). The one-shot
    /// completes, its activity `finished` for 15 min; the weekly alarm's activity counts down to next Friday.
    @Test(arguments: [false, true]) func aFireSuspendedWhileTheRingerStartsEndsAsALateFire(weekly: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let alarm = weekly ? Alarm.at(k, hour: 9, minute: 5).weekly(.friday) : Alarm.countdown(k, .minutes(5))
            let ticket = try await h.engine.schedule(alarm.ringsUntilStopped().liveActivity(), keepAlive: false,
                                                     criticalAlerts: false)
            h.ringer.ringGate.close(parking: 1)
            h.time.advance(to: Self.friday)
            await h.ringer.ringGate.awaitParked()
            h.time.advance(by: 3600)
            h.ringer.ringGate.open()
            #expect(await h.time.armed() == (weekly ? Self.nextFriday : .distantFuture), "the fire is over, unrung")
            if weekly { await h.engine.cancel(k) }
            let shown: [AlarmEvent] = weekly ? [.liveActivity(.updated)] : []
            #expect(await collect(&events, until: weekly ? .cancelled : .completed)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: weekly ? 6 : 1, at: Self.friday)] + shown + [.liveActivity(.ended)])
            let next: [ActivityPhaseSnapshot] = weekly ? [.counting(start: Self.t0, fire: Self.nextFriday)] : []
            #expect(h.activities.updates.map(\.phase) == next, "never a ringing phase")
            if !weekly {
                #expect(h.activities.ends == [.init(id: "activity-1", phase: .finished(at: Self.friday),
                                                    dismissAfter: Self.friday.addingTimeInterval(900))])
            }
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1, "started, then silenced at once")
        }
    }

    /// A stop lands while the fire of `k`, suspended in its ringer's start past the window, silences that ringer: the
    /// fire already ended as a late fire, so the stop finds nothing ringing and emits no `.stopped`; the one-shot
    /// completes. For the weekly alarm with a Live Activity, the stop and the late fire's own after-step each show the
    /// next occurrence: two identical updates, as when a stop lands on any late fire's after-step (a known residual).
    @Test(arguments: [false, true]) func aStopWhileALateFireSilencesItsRingerEmitsNoStopped(weekly: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let alarm = weekly ? Alarm.at(k, hour: 9, minute: 5).weekly(.friday).liveActivity()
                : Alarm.countdown(k, .minutes(5))
            let ticket = try await h.engine.schedule(alarm.ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.ringer.ringGate.close(parking: 1)
            h.ringer.stopGate.close(parking: 1)
            h.time.advance(to: Self.friday)
            await h.ringer.ringGate.awaitParked()
            h.time.advance(by: 3600)
            h.ringer.ringGate.open()
            await h.ringer.stopGate.awaitParked()
            await h.engine.stop(k, by: .user)
            h.ringer.stopGate.open()
            #expect(await h.time.armed() == (weekly ? Self.nextFriday : .distantFuture), "the fire is over, unrung")
            if weekly { await h.engine.cancel(k) }
            let requested: [AlarmEvent] = weekly ? [.liveActivity(.requested(id: "activity-1"))] : []
            let shown: [AlarmEvent] = weekly ? [.liveActivity(.updated), .liveActivity(.updated), .liveActivity(.ended)]
                : []
            #expect(await collect(&events, until: weekly ? .cancelled : .completed)
                == [.scheduled(ticket.delivery)] + requested + [.fired(occurrence: weekly ? 6 : 1, at: Self.friday)]
                    + shown)
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }
}
