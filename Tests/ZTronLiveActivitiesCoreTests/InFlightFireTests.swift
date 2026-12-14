import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// A stop, a cancel, a replacement or a reconciliation that lands while a call of the same alarm is suspended (the
/// fourth and fifth P10 reviews). An on-time in-process fire that rung E will ring records the occurrence until it sets
/// the ring (`Engine.firing`): a stop or a removal from the clock that lands before then ends it with the one
/// `.stopped`, a cancel forgets it, and the fire rings it no further (its ringer never starts, or is silenced at once
/// if it was starting); a reconciliation leaves the alarm to the fire. Once the ring is set, `.ringing` follows the
/// activity update only if no stop ended the ring meanwhile. A stop, a cancel or a removal that waited for the ringer
/// acts afterwards only on the alarm it found, never on a replacement scheduled under the same id meanwhile.
///
/// Each test parks a call in a fake (a gate that parks one caller; the first test parks a second call at a second
/// gate), makes the other calls, opens the gates, and reads the events once the fire loop is asleep again
/// (`FakeTimeSource.armed()`) or the parked call has returned. While a call is parked the tests wait only on events
/// that an already-awaited call emitted, or on terminal events (`Harness.send(_:thenRemoving:)`).
@Suite struct InFlightFireTests {
    static let t0 = Harness.t0
    static let friday = Fixtures.date(2026, 3, 27, 9, 5, in: Fixtures.rome)
    static let nextFriday = Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome)

    /// `id` firing at 09:05 today, ringing until stopped: a one-shot (occurrence 1) or weekly on Friday (occurrence 6).
    private static func alarm(_ id: AlarmID, weekly: Bool) -> Alarm {
        let alarm = weekly ? Alarm.at(id, hour: 9, minute: 5).weekly(.friday) : Alarm.countdown(id, .minutes(5))
        return alarm.ringsUntilStopped()
    }

    /// The stop lands while the fire waits for the activity's `.ringing` update, rung E already ringing: its
    /// `.stopped(.user)` goes out at once, and the resumed fire reports its update but no `.ringing`, which would say
    /// the alarm rings after the Stop. The one-shot then completes; the weekly alarm counts down to next Friday.
    @Test(arguments: [false, true]) func aStopDuringTheRingingUpdateIsNotFollowedByRinging(weekly: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let ticket = try await h.engine.schedule(Self.alarm(k, weekly: weekly).liveActivity(), keepAlive: false,
                                                     criticalAlerts: false)
            h.activities.updateGate.close(parking: 1)
            h.ringer.stopGate.close(parking: 1)
            h.time.advance(to: Self.friday)
            await h.activities.updateGate.awaitParked()
            let stopping = Task { [engine = h.engine] in await engine.stop(k, by: .user) }
            await h.ringer.stopGate.awaitParked()
            h.activities.updateGate.open()
            #expect(await h.time.armed() == (weekly ? Self.nextFriday : .distantFuture), "the fire is over")
            h.ringer.stopGate.open()
            await stopping.value
            if weekly { await h.engine.cancel(k) }
            let shown: [AlarmEvent] = weekly ? [.liveActivity(.updated)] : []
            #expect(await collect(&events, until: weekly ? .cancelled : .completed)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: weekly ? 6 : 1, at: Self.friday), .stopped(.user), .liveActivity(.updated)]
                    + shown + [.liveActivity(.ended)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// The stop lands while the fire, `.fired` already out, tops up (parked in `pendingIdentifiers`) before it rings:
    /// the stop ends that fire like a ring, with one `.stopped(.user)` (then `.completed` for the one-shot), and the
    /// fire never starts the ringer. A cancel there forgets the fire with the alarm: `.cancelled`, nothing rings.
    @Test(arguments: [false, true], [false, true])
    func aStopOrCancelBeforeTheFireRingsEndsIt(weekly: Bool, cancelling: Bool) async throws {
        try await withHarness { h in
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let ticket = try await h.engine.schedule(Self.alarm(k, weekly: weekly), keepAlive: false,
                                                     criticalAlerts: false)
            await h.parkTheLoop(at: Self.friday)
            if cancelling { await h.engine.cancel(k) } else { await h.engine.stop(k, by: .user) }
            h.notifications.pendingGate.open()
            let stays = weekly && !cancelling
            #expect(await h.time.armed() == (stays ? Self.nextFriday : .distantFuture), "the fire is over, unrung")
            if stays { await h.engine.cancel(k) }
            #expect(await collect(&events, until: weekly || cancelling ? .cancelled : .completed)
                == [.scheduled(ticket.delivery), .fired(occurrence: weekly ? 6 : 1, at: Self.friday)]
                    + (cancelling ? [] : [.stopped(.user)]))
            #expect(h.ringer.rings.isEmpty && h.ringer.stops == 0)
        }
    }

    /// One tap on AlarmKit's Stop while the fire of the one-shot `k` tops up, `.fired` already out and rung E not
    /// ringing yet, reaches the engine as the `.removed(k)` update and as the Stop intent's `stop(k, by: .user)`, in
    /// either order: the first ends the fire with the one `.stopped(.user)` and completes the alarm, the second finds
    /// nothing, and the fire never starts the ringer.
    @Test(arguments: [false, true]) func aStopTapBeforeTheFireRingsEndsItOnce(removalFirst: Bool) async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let k: AlarmID = "k", m: AlarmID = "m"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let one = try await h.engine.schedule(Self.alarm(k, weekly: false), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            #expect(one.delivery.rung == .alarmKit)
            await h.parkTheLoop(at: Self.friday)
            if removalFirst {
                await h.send(.removed(k), thenRemoving: m)
                await h.engine.stop(k, by: .user)
            } else {
                await h.engine.stop(k, by: .user)
                await h.send(.removed(k), thenRemoving: m)
            }
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == .distantFuture, "the fire is over, unrung")
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.friday), .stopped(.user)])
            #expect(h.ringer.rings.isEmpty && h.ringer.stops == 0)
        }
    }

    /// A reconciliation (the scene became active) lands while the fire of the one-shot `k`, on rung E alone, tops up
    /// with `.fired` already out: step (1) leaves the alarm to the fire as it leaves a ring, so rung E rings it, and
    /// the ring ends as usual, at its timeout, before `.completed`.
    @Test func aReconciliationDuringTheFireLeavesItToRing() async throws {
        try await withHarness { h in
            h.notifications.set(.nothing)
            let k: AlarmID = "k"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            let one = try await h.engine.schedule(Self.alarm(k, weekly: false), keepAlive: false, criticalAlerts: false)
            #expect(one.delivery.rung == .inProcessOnly)
            await h.parkTheLoop(at: Self.friday)
            await h.engine.reconcile()
            h.notifications.pendingGate.open()
            let timeout = Self.friday.addingTimeInterval(120)
            #expect(await h.time.armed() == timeout, "asleep until the ring times out")
            h.time.advance(to: timeout)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.friday), .ringing(occurrence: 1),
                    .stopped(.timeout)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// The stop lands while the ringer starts for the fire (parked in `ring`): one `.stopped(.user)`; the fire silences
    /// the ringer it just started and reports no `.ringing`.
    @Test func aStopWhileTheRingerStartsSilencesIt() async throws {
        try await withHarness { h in
            let w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            let weekly = try await h.engine.schedule(Self.alarm(w, weekly: true), keepAlive: false,
                                                     criticalAlerts: false)
            h.ringer.ringGate.close(parking: 1)
            h.time.advance(to: Self.friday)
            await h.ringer.ringGate.awaitParked()
            await h.engine.stop(w, by: .user)
            h.ringer.ringGate.open()
            #expect(await h.time.armed() == Self.nextFriday, "the fire is over, the ring ended")
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 6, at: Self.friday), .stopped(.user)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1, "started, then silenced at once")
        }
    }

    /// The stop lands while the fire takes the ringer from another alarm's ring (parked in `stop`): one
    /// `.stopped(.user)`, `.completed`, and the fire never starts the ringer again; `x` ends with `.nextOccurrence`.
    @Test func aStopWhileTheFireTakesTheRingerEndsIt() async throws {
        try await withHarness { h in
            let x: AlarmID = "x", k: AlarmID = "k"
            var xEvents = await h.engine.events(of: x).makeAsyncIterator()
            var events = await h.engine.events(of: k).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(x, .minutes(1)).ringsUntilStopped(), keepAlive: false,
                                            criticalAlerts: false)
            let one = try await h.engine.schedule(.countdown(k, .minutes(2)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            h.time.advance(to: Self.t0.addingTimeInterval(60))
            await collect(&xEvents, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close(parking: 1)
            h.time.advance(to: Self.t0.addingTimeInterval(120))
            await h.ringer.stopGate.awaitParked()
            await h.engine.stop(k, by: .user)
            h.ringer.stopGate.open()
            #expect(await h.time.armed() == .distantFuture, "the fire is over, unrung")
            #expect(await collect(&xEvents, until: .completed) == [.stopped(.nextOccurrence)])
            #expect(await collect(&events, until: .completed)
                == [.scheduled(one.delivery), .fired(occurrence: 1, at: Self.t0.addingTimeInterval(120)),
                    .stopped(.user)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1, "only `x` rang")
        }
    }

    /// How the first call of `aReplacementWhileTheRingerStopsSurvives` ends the ring.
    enum Ending: CaseIterable, Sendable { case stop, cancel, removal }

    /// A snooze: `k` rings on rung A and rung E; the user's Stop (or the host's cancel, or the removal from the clock)
    /// waits for the ringer while the host schedules `k` again. The first call's `.stopped` went out before it waited,
    /// the replacement's `.cancelled` ended the old alarm, and the resumed call leaves the replacement alone: it stays
    /// scheduled with its AlarmKit alarm, and its stream carries nothing more until the test cancels it.
    @Test(arguments: Ending.allCases) func aReplacementWhileTheRingerStopsSurvives(ending: Ending) async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let k: AlarmID = "k", m: AlarmID = "m"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            var marker = await h.engine.events(of: m).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(k, .seconds(30)).ringsUntilStopped(), keepAlive: false,
                                            criticalAlerts: false)
            _ = try await h.engine.schedule(Harness.marker(m), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 30)
            await collect(&events, until: .ringing(occurrence: 1))
            h.ringer.stopGate.close(parking: 1)
            let first = Task { [engine = h.engine, clock = h.clock] in
                switch ending {
                case .stop: await engine.stop(k, by: .user)
                case .cancel: await engine.cancel(k)
                case .removal: clock.send(.removed(k))
                }
            }
            await h.ringer.stopGate.awaitParked()
            let new = try await h.engine.schedule(.countdown(k, .minutes(9)).ringsUntilStopped(), keepAlive: false,
                                                  criticalAlerts: false)
            h.ringer.stopGate.open()
            await first.value
            // Clock updates are handled in order: once `m` completes, a removal of `k` was handled too.
            h.clock.send(.removed(m))
            await collect(&marker, until: .completed)
            #expect(await h.engine.tickets.map(\.scheduledAt) == [new.scheduledAt], "the replacement stays")
            #expect(h.clock.held[k]?.scheduledAt == new.scheduledAt, "with its AlarmKit alarm")
            #expect(await collect(&events, until: .scheduled(new.delivery))
                == [.stopped(ending == .cancel ? .host : .user), .cancelled])
            await h.engine.cancel(k)
            #expect(await collect(&events, until: .cancelled) == [])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }
}
