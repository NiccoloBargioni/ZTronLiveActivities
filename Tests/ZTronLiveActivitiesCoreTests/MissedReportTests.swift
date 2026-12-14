import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// Who reports a missed occurrence of a recurring alarm (I-6, the sixth P10 review): a refresh drops an occurrence
/// beyond its lateness window, and reports it fired first when it is evidence of a fire. Once the fire loop runs,
/// activation's reconciliation has already dealt with the time the app was dead, so every miss came due while the
/// process lived and the loop would have fired it late: the top-ups of the loop, of a stop, of a cancel and of a
/// replacing `schedule` report it on every rung. Before the loop starts (inside activation's reconciliation) and in
/// reconciliation itself, only a clock rung's miss is evidence (a relaunch never invents an in-process fire); a missed
/// C or D occurrence is reported through its delivered notification.
///
/// The tests park a call in a fake (a gate that parks one caller), move the fake clock, make the other calls, and read
/// the events once the loop is asleep again (`FakeTimeSource.armed()`) or on the global stream up to a marker alarm.
@Suite struct MissedReportTests {
    static let t0 = Harness.t0
    static let saturday = Fixtures.date(2026, 3, 28, 9, 5, in: Fixtures.rome)
    static let sunday = Fixtures.date(2026, 3, 29, 9, 5, in: Fixtures.rome)

    private static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// How `aStopOrCancelTopUpReportsAnotherAlarmsMissedOccurrences` makes the call that tops up first.
    enum Ending: CaseIterable, Sendable { case cancel, stopOneShot, stopRecurring, replace }

    /// The review's case: the loop wakes on Friday and the process stays suspended in the top-up of the chime `a`'s
    /// late fire until Sunday 09:10; meanwhile the weekly `w` on rung D or E came due on Saturday and on Sunday (on D
    /// the system delivered both notifications). A call of the host's tops up before the loop does: a cancel of `k`,
    /// a stop of `k` (a one-shot or recurring), or `k` scheduled again. Its refresh reports both of `w`'s occurrences,
    /// beyond their window, before it drops them, as the loop's late fires would have; a reconciliation then finds
    /// both deliveries (on D) already reported.
    @Test(arguments: Ending.allCases, [DeliveryRung.notification, .inProcessOnly])
    func aStopOrCancelTopUpReportsAnotherAlarmsMissedOccurrences(ending: Ending, rung: DeliveryRung) async throws {
        try await withHarness { h in
            if rung == .inProcessOnly { h.notifications.set(.nothing) }
            let a: AlarmID = "a", k: AlarmID = "k", w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            let other = ending == .stopRecurring ? Alarm.every(k, .hours(1)) : Alarm.countdown(k, .hours(1))
            _ = try await h.engine.schedule(other, keepAlive: false, criticalAlerts: false)
            let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.saturday, .sunday)
                .ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == rung)
            await h.parkTheLoop(at: Self.at(60))
            h.time.advance(to: Self.sunday.addingTimeInterval(300))
            if rung == .notification {
                h.notifications.deliver("ztron.w.7.0", at: Self.saturday)
                h.notifications.deliver("ztron.w.1.0", at: Self.sunday)
            }
            switch ending {
            case .cancel: await h.engine.cancel(k)
            case .stopOneShot, .stopRecurring: await h.engine.stop(k)
            case .replace: _ = try await h.engine.schedule(.countdown(k, .hours(2)), keepAlive: false,
                                                           criticalAlerts: false)
            }
            h.notifications.pendingGate.open()
            let next = switch ending {
            case .cancel, .stopOneShot: Fixtures.date(2026, 4, 4, 9, 5, in: Fixtures.rome)
            case .stopRecurring: Fixtures.date(2026, 3, 29, 10, 0, in: Fixtures.rome)
            case .replace: Fixtures.date(2026, 3, 29, 11, 10, in: Fixtures.rome)
            }
            #expect(await h.time.armed() == next, "asleep until the next fire")
            await h.engine.reconcile()
            await h.engine.cancel(w)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(weekly.delivery), .fired(occurrence: 7, at: Self.saturday),
                    .fired(occurrence: 1, at: Self.sunday)])
        }
    }

    /// The review's case for a bounded alarm: the loop wakes for the chime `a` and the process stays suspended in its
    /// fire's top-up until all three occurrences of `p` passed their window. The host's cancel of `k` tops up first and
    /// reports them; the loop then completes `p` (its activity `finished` for 15 min), as its late fires would have.
    @Test func aCancelTopUpReportingABoundedAlarmLetsTheLoopCompleteIt() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", k: AlarmID = "k", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(5)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(k, .hours(1)), keepAlive: false, criticalAlerts: false)
            let ticket = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(3).liveActivity(),
                                                     keepAlive: false, criticalAlerts: false)
            await h.parkTheLoop(at: Self.at(5))
            h.time.advance(to: Self.at(100))
            await h.engine.cancel(k)
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == .distantFuture, "nothing left to fire")
            #expect(await h.engine.ticket(p) == nil, "completed")
            #expect(h.activities.ends == [.init(id: "activity-1", phase: .finished(at: Self.at(30)),
                                                dismissAfter: Self.at(930))])
            // A no-op once `p` completed; were it still registered, this ends its stream instead of a hang.
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .completed)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 1, at: Self.at(10)), .fired(occurrence: 2, at: Self.at(20)),
                    .fired(occurrence: 3, at: Self.at(30)), .liveActivity(.ended)])
        }
    }

    /// The host stops the periodic `p` while rung E rings its occurrence 1, and the process stays suspended in the
    /// ringer's `stop` until occurrence 2 is past its window (the loop meanwhile parked in the top-up of the chime
    /// `a`'s fire). The stop's own top-up reports occurrence 2 after the `.stopped`, and the stop runs `p`'s one
    /// after-step: the activity shows occurrence 3 once.
    @Test func aStoppedAlarmsOwnMissDuringTheStopIsReportedWithOneStep() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(p, .minutes(5)).ringsUntilStopped().liveActivity(),
                                                     keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(a, .seconds(330)), keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Self.at(300))
            #expect(await collect(&events, until: .ringing(occurrence: 1))
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")),
                    .fired(occurrence: 1, at: Self.at(300)), .liveActivity(.updated)])
            await h.parkTheLoop(at: Self.at(330))
            h.ringer.stopGate.close(parking: 1)
            let stopping = Task { [engine = h.engine] in await engine.stop(p) }
            await h.ringer.stopGate.awaitParked()
            h.time.advance(to: Self.at(750))
            h.ringer.stopGate.open()
            await stopping.value
            h.notifications.pendingGate.open()
            #expect(await h.time.armed() == Self.at(900), "asleep until occurrence 3")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.stopped(.host), .fired(occurrence: 2, at: Self.at(600)), .liveActivity(.updated),
                    .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase)
                == [.ringing(since: Self.at(300)), .waiting(next: Self.at(900), interval: .minutes(5), occurrence: 3,
                                                           total: nil)])
        }
    }

    /// A relaunch: the Stop action of the notification that launched the app (`stop(k)`) lands while activation's
    /// reconciliation waits for the delivered notifications, before the loop starts. Its top-up refreshes `p`, on rung
    /// D or E, whose five occurrences all passed while the app was dead and left no delivered notification: nothing
    /// reports them, and step (1) completes `p` with `.completed` alone.
    @Test(arguments: [DeliveryRung.notification, .inProcessOnly])
    func aStopInsideActivationsReconciliationReportsNoDeadTimeMiss(rung: DeliveryRung) async throws {
        let h = Harness()
        defer { h.remove() }
        if rung == .inProcessOnly { h.notifications.set(.nothing) }
        await h.engine.activate()
        let p: AlarmID = "p", k: AlarmID = "k"
        let periodic = try await h.engine.schedule(.every(p, .seconds(10)).occurrences(5), keepAlive: false,
                                                   criticalAlerts: false)
        _ = try await h.engine.schedule(.countdown(k, .hours(1)), keepAlive: false, criticalAlerts: false)
        #expect(periodic.delivery.rung == rung)
        await h.engine.shutdown()
        h.time.advance(to: Self.at(120))
        let relaunched = h.relaunched()
        var global = await relaunched.events().makeAsyncIterator()
        h.notifications.deliveredGate.close(parking: 1)
        let activating = Task { await relaunched.activate() }
        await h.notifications.deliveredGate.awaitParked()
        await relaunched.stop(k, by: .user)
        h.notifications.deliveredGate.open()
        await activating.value
        _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
        let seen = await collect(&global, untilEventOf: "marker")
        #expect(seen.filter { $0.id == p }.map(\.event) == [.completed], "no fire invented for the dead time")
        #expect(seen.filter { $0.id == k }.map(\.event) == [.completed])
        await relaunched.shutdown()
    }
}
