import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The after-fire step a report owes, where a stop, a cancel or a replacement of the reported alarm interleaves with
/// the wake that reported it (the sixth P10 review): a stop runs the alarm's step itself (its own `.stopped`, its
/// activity ended at once or showing the next occurrence), so the wake never runs a second one, not even when the stop
/// is still suspended as the wake ends; a cancel of the ringing alarm (a replacing `schedule`'s too) leaves it no step
/// at all, also while it waits for the ringer; an alarm scheduled again under the reported id is another alarm and gets
/// nothing from the old report.
///
/// Each test parks calls in fakes (gates that park one caller), opens the gates in a fixed order, and reads the events
/// once the loop is asleep again (`FakeTimeSource.armed()`) and the parked calls returned.
@Suite struct OwedAfterStepRaceTests {
    static let t0 = Harness.t0

    private static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// The occurrences `range` of `p` (every 10 s from t0) as `.fired` events.
    private static func fired(_ range: ClosedRange<Int>) -> [AlarmEvent] {
        range.map { AlarmEvent.fired(occurrence: $0, at: at(10 * Double($0))) }
    }

    /// The top-up of `a`'s late fire reports `p`'s occurrence 1 and the loop parks there; the stop counts 2 … 4 and
    /// shows occurrence 5. One update: the wake leaves the stopped `p` alone.
    @Test func aStopAfterAnotherFireReportedItsMissUpdatesTheActivityOnce() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).liveActivity(), keepAlive: false,
                                                     criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(45))
            await h.engine.stop(p)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.at(50), "asleep until occurrence 5")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1"))] + Self.fired(1 ... 4)
                    + [.stopped(.host), .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase)
                == [.waiting(next: Self.at(50), interval: .seconds(10), occurrence: 5, total: nil)])
        }
    }

    /// The loop parks in the `add` of the top-up of `a`'s late fire, which reported `p`'s occurrence 1; the stop
    /// counts 2 … 4 and parks in its own top-up; the wake ends while the stop is still suspended. The stop alone
    /// shows occurrence 5: one update.
    @Test func aStopSuspendedAcrossTheReportingWakeEndUpdatesTheActivityOnce() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).liveActivity(), keepAlive: false,
                                                     criticalAlerts: false)
            h.notifications.addGate.close(parking: 1)
            h.time.advance(to: Self.at(45))
            await h.notifications.addGate.awaitParked()
            #expect(h.log.matching("notifications.add").last == "notifications.add([\"ztron.p.25.0\"])")
            h.notifications.pendingGate.close(parking: 1)
            let stopping = Task { [engine = h.engine] in await engine.stop(p) }
            await h.notifications.pendingGate.awaitParked()
            h.notifications.addGate.open()
            #expect(await h.time.armed() == Self.at(50), "asleep until occurrence 5")
            h.notifications.pendingGate.open()
            await stopping.value
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1"))] + Self.fired(1 ... 4)
                    + [.stopped(.host), .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase)
                == [.waiting(next: Self.at(50), interval: .seconds(10), occurrence: 5, total: nil)])
        }
    }

    /// One wake: `b`'s late top-up reports `p`'s occurrences 1 and 2, and occurrence 3 rings, parked in its ringing
    /// update. The user's stop ends that ring and parks in the ringer's `stop` while the wake ends. The stop then runs
    /// `p`'s step alone: the last occurrence completes with its activity ended at once (a user's stop, §8.6), or the
    /// activity shows occurrence 4, once.
    @Test(arguments: [false, true]) func aUserStopSuspendedAcrossTheWakeEndRunsTheStepOnce(last: Bool) async throws {
        try await withHarness { h in
            let b: AlarmID = "b", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(b, .seconds(170)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .minutes(3)).occurrences(last ? 3 : 4)
                .ringsUntilStopped().liveActivity(), keepAlive: false, criticalAlerts: false)
            h.activities.updateGate.close(parking: 1)
            h.ringer.stopGate.close(parking: 1)
            h.time.advance(to: Self.at(550))
            await h.activities.updateGate.awaitParked()
            let stopping = Task { [engine = h.engine] in await engine.stop(p, by: .user) }
            await h.ringer.stopGate.awaitParked()
            h.activities.updateGate.open()
            #expect(await h.time.armed() == (last ? .distantFuture : Self.at(720)), "the wake is over")
            h.ringer.stopGate.open()
            await stopping.value
            if !last { await h.engine.cancel(p) }
            let fired = (1 ... 3).map { AlarmEvent.fired(occurrence: $0, at: Self.at(180 * Double($0))) }
            let shown: [AlarmEvent] = last ? [] : [.liveActivity(.updated)]
            #expect(await collect(&events, until: last ? .completed : .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1"))] + fired
                    + [.stopped(.user), .liveActivity(.updated)] + shown + [.liveActivity(.ended)])
            let next: [ActivityPhaseSnapshot] = last ? []
                : [.waiting(next: Self.at(720), interval: .minutes(3), occurrence: 4, total: 4)]
            #expect(h.activities.updates.map(\.phase) == [.ringing(since: Self.at(540))] + next)
            #expect(h.activities.ends == [.init(id: "activity-1", phase: nil, dismissAfter: nil)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// The same wake, with the host's cancel of `p` (or the cancel inside a replacing `schedule`) in place of the stop:
    /// it ends the ring and parks in the ringer's `stop` while the wake ends. The wake leaves `p` to the cancel:
    /// `.cancelled` with the activity ended at once (§8.6), never `.completed` with a `finished` phase kept 15 min
    /// nor an update for occurrence 4; a replacement's `.scheduled` follows on the stream the cancel kept open (R-24).
    @Test(arguments: [false, true], [false, true])
    func aCancelSuspendedAcrossTheWakeEndRunsNoStep(replacing: Bool, last: Bool) async throws {
        try await withHarness { h in
            let b: AlarmID = "b", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(b, .seconds(170)), keepAlive: false, criticalAlerts: false)
            let alarm = Alarm.every(p, .minutes(3)).occurrences(last ? 3 : 4).ringsUntilStopped()
            let ticket = try await h.engine.schedule(alarm.liveActivity(), keepAlive: false, criticalAlerts: false)
            h.activities.updateGate.close(parking: 1)
            h.ringer.stopGate.close(parking: 1)
            h.time.advance(to: Self.at(550))
            await h.activities.updateGate.awaitParked()
            let cancelling = Task { [engine = h.engine] () async throws -> AlarmTicket? in
                guard replacing else {
                    await engine.cancel(p)
                    return nil
                }
                return try await engine.schedule(alarm, keepAlive: false, criticalAlerts: false)
            }
            await h.ringer.stopGate.awaitParked()
            h.activities.updateGate.open()
            #expect(await h.time.armed() == (last ? .distantFuture : Self.at(720)), "the wake is over")
            h.ringer.stopGate.open()
            let new = try await cancelling.value
            let fired = (1 ... 3).map { AlarmEvent.fired(occurrence: $0, at: Self.at(180 * Double($0))) }
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1"))] + fired
                    + [.stopped(.host), .liveActivity(.updated), .liveActivity(.ended)])
            if let new {
                #expect(await next(&events) == .scheduled(new.delivery), "on the stream the cancel kept open")
                await h.engine.cancel(p)
                #expect(await collect(&events, until: .cancelled) == [])
            }
            #expect(h.activities.updates.map(\.phase) == [.ringing(since: Self.at(540))])
            #expect(h.activities.ends == [.init(id: "activity-1", phase: nil, dismissAfter: nil)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// `p` is replaced (scheduled again under its id, now with a Live Activity) while the top-up of `a`'s late fire,
    /// which reported the old `p`'s occurrence 1, waits in the system's `add`. The new `p` is another alarm: the old
    /// report leaves its activity alone.
    @Test func aReplacementOfTheReportedAlarmGetsNothingFromTheOldReport() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let old = try await h.engine.schedule(.every(p, .seconds(10)), keepAlive: false, criticalAlerts: false)
            h.notifications.addGate.close(parking: 1)
            h.time.advance(to: Self.at(45))
            await h.notifications.addGate.awaitParked()
            let new = try await h.engine.schedule(.every(p, .seconds(10)).liveActivity(), keepAlive: false,
                                                  criticalAlerts: false)
            #expect(await collect(&events, until: .cancelled) == [.scheduled(old.delivery)] + Self.fired(1 ... 1))
            h.notifications.addGate.open()
            await collect(&aEvents, until: .completed)
            #expect(await h.time.armed() == Self.at(55), "asleep until the new occurrence 1")
            #expect(h.activities.updates.isEmpty, "the new alarm's activity is left alone")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(new.delivery), .liveActivity(.requested(id: "activity-1")), .liveActivity(.ended)])
        }
    }
}
