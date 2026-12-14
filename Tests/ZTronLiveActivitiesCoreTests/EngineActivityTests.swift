import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-ENG-4 (SPEC R-05, D-9, §8.6): Live Activity requests, deferrals and ends; §6.4 keep-alive.
@Suite struct EngineActivityTests {
    static let t0 = Harness.t0

    @Test func requestedOnScheduleUpdatedOnFireEndedOnTimeout() async throws {
        try await withHarness { h in
            let id: AlarmID = "la"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let alarm = Alarm.countdown(id, .minutes(10)).ringsUntilStopped(timeout: .seconds(10)).liveActivity()
            let ticket = try await h.engine.schedule(alarm, keepAlive: false, criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(600)
            #expect(ticket.liveActivityID == "activity-1")
            #expect(await next(&events) == .scheduled(ticket.delivery))
            #expect(await next(&events) == .liveActivity(.requested(id: "activity-1")))
            #expect(h.activities.requests.map(\.phase) == [.counting(start: Self.t0, fire: fire)])
            #expect(h.activities.requests.map(\.staleDate) == [fire] && h.activities.requests[0].alarm.id == id)
            h.time.advance(to: fire)
            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .liveActivity(.updated))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.activities.updates == [.init(id: "activity-1", phase: .ringing(since: fire), staleDate: nil)])
            h.time.advance(to: fire.addingTimeInterval(10))
            #expect(await next(&events) == .stopped(.timeout))
            #expect(await next(&events) == .liveActivity(.ended))
            #expect(await next(&events) == .completed)
            #expect(h.activities.ends == [.init(id: "activity-1", phase: .finished(at: fire), dismissAfter: fire.addingTimeInterval(900))])
        }
    }

    @Test func hostStopEndsImmediately() async throws {
        try await withHarness { h in
            let id: AlarmID = "la-stop"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&events, until: .liveActivity(.requested(id: "activity-1")))
            await h.engine.cancel(id)
            #expect(await next(&events) == .liveActivity(.ended))
            #expect(await next(&events) == .cancelled)
            #expect(h.activities.ends == [.init(id: "activity-1", phase: nil, dismissAfter: nil)])
            #expect(h.activities.active.isEmpty)
        }
    }

    @Test func deferredUntilForegroundAndWithinTheWindow() async throws {
        try await withHarness { h in
            let id: AlarmID = "la-later"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            await h.engine.setForeground(false)
            _ = try await h.engine.schedule(.countdown(id, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&events, until: .liveActivity(.deferred(reason: "the app is not in the foreground")))
            #expect(h.activities.requests.isEmpty)
            await h.engine.setForeground(true)
            await h.engine.reconcile()
            #expect(await next(&events) == .liveActivity(.requested(id: "activity-1")))
            #expect(await h.engine.ticket(id)?.liveActivityID == "activity-1")
            let far: AlarmID = "la-far"
            var farEvents = await h.engine.events(of: far).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(far, .hours(9)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&farEvents, until: .liveActivity(.deferred(reason: "the next fire is more than 8 hours away")))
            await h.engine.reconcile()
            h.time.advance(by: 3_600)
            await h.engine.reconcile()
            #expect(await next(&farEvents) == .liveActivity(.requested(id: "activity-2")))
            #expect(h.activities.requests.last?.phase == .counting(start: Self.t0, fire: Self.t0.addingTimeInterval(9 * 3_600)))
        }
    }

    @Test func authorizationFailuresAndRungA() async throws {
        try await withHarness { h in
            let denied: AlarmID = "la-denied"
            var deniedEvents = await h.engine.events(of: denied).makeAsyncIterator()
            h.activities.set(enabled: .denied)
            _ = try await h.engine.schedule(.countdown(denied, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&deniedEvents, until: .liveActivity(.deferred(reason: "live activities are not authorized")))
            h.activities.set(enabled: .unavailable)
            let unavailable: AlarmID = "la-unavailable"
            var unavailableEvents = await h.engine.events(of: unavailable).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(unavailable, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&unavailableEvents, until: .liveActivity(.unavailable(reason: "live activities are unavailable on this host")))
            let count = h.log.all.count
            await h.engine.reconcile()
            #expect(h.activities.requests.isEmpty && h.log.all.count > count)
            h.activities.set(enabled: .authorized)
            h.activities.failRequests(with: AlarmError.backend("visibility"))
            await h.engine.reconcile()
            #expect(await next(&deniedEvents) == .liveActivity(.deferred(reason: "backend(\"visibility\")")))
            #expect(await next(&unavailableEvents) == .liveActivity(.deferred(reason: "backend(\"visibility\")")))
            h.activities.failRequests(with: nil)
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "la-a"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(a, .minutes(5)).ringsUntilStopped().liveActivity(), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .alarmKit && ticket.liveActivityID == nil)
            #expect(await next(&aEvents) == .scheduled(ticket.delivery))
            await h.engine.reconcile()
            #expect(h.activities.requests.map(\.alarm.id) == [denied, unavailable])
            let plain: AlarmID = "plain"
            _ = try await h.engine.schedule(.countdown(plain, .minutes(5)), keepAlive: false, criticalAlerts: false)
            #expect(h.activities.requests.count == 2)
        }
    }

    @Test func periodicAndWeeklyPhases() async throws {
        try await withHarness { h in
            let p: AlarmID = "la-periodic"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            _ = try await h.engine.schedule(.every(p, .minutes(1)).occurrences(3).liveActivity().sound(Harness.pcm()), keepAlive: false, criticalAlerts: false)
            let first = Self.t0.addingTimeInterval(60)
            await collect(&events, until: .liveActivity(.requested(id: "activity-1")))
            #expect(h.activities.requests[0].phase == .waiting(next: first, interval: .minutes(1), occurrence: 1, total: 3))
            #expect(h.activities.requests[0].staleDate == first)
            h.time.advance(to: first)
            #expect(await next(&events) == .fired(occurrence: 1, at: first))
            #expect(await next(&events) == .liveActivity(.updated))
            #expect(await next(&events) == .ringing(occurrence: 1))
            h.time.advance(to: first.addingTimeInterval(0.1))
            #expect(await next(&events) == .liveActivity(.updated))
            #expect(h.activities.updates.map(\.phase) == [.ringing(since: first), .waiting(next: first.addingTimeInterval(60), interval: .minutes(1), occurrence: 2, total: 3)])
            h.time.advance(to: first.addingTimeInterval(60))
            await collect(&events, until: .ringing(occurrence: 2))
            await h.engine.stop(p)
            #expect(await next(&events) == .stopped(.host))
            #expect(await next(&events) == .liveActivity(.updated))
            #expect(h.activities.updates.last?.phase == .waiting(next: first.addingTimeInterval(120), interval: .minutes(1), occurrence: 3, total: 3))
            h.time.advance(to: first.addingTimeInterval(120))
            await collect(&events, until: .ringing(occurrence: 3))
            h.time.advance(by: 0.1)
            #expect(await next(&events) == .liveActivity(.ended))
            #expect(await next(&events) == .completed)
            #expect(h.activities.ends.last == .init(id: "activity-1", phase: .finished(at: first.addingTimeInterval(120)), dismissAfter: first.addingTimeInterval(1_020)))
            let w: AlarmID = "la-weekly"
            var weekly = await h.engine.events(of: w).makeAsyncIterator()
            let scheduledAt = h.time.now
            _ = try await h.engine.schedule(.at(w, hour: 9, minute: 30).weekly(.friday).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&weekly, until: .liveActivity(.requested(id: "activity-2")))
            let fire = Fixtures.date(2026, 3, 27, 9, 30, in: Fixtures.rome)
            #expect(h.activities.requests.last?.phase == .counting(start: scheduledAt, fire: fire))
            h.time.advance(to: fire)
            await collect(&weekly, until: .ringing(occurrence: 6))
            h.time.advance(by: 2)
            #expect(await next(&weekly) == .liveActivity(.updated))
            #expect(h.activities.updates.last?.phase == .counting(start: scheduledAt, fire: Fixtures.date(2026, 4, 3, 9, 30, in: Fixtures.rome)))
            let unbounded: AlarmID = "la-unbounded"
            _ = try await h.engine.schedule(.every(unbounded, .minutes(2)).liveActivity(), keepAlive: false, criticalAlerts: false)
            #expect(h.activities.requests.last?.phase == .waiting(next: h.time.now.addingTimeInterval(120), interval: .minutes(2), occurrence: 1, total: nil))
        }
    }

    /// A late wake: the late fire of occurrence 1 reports occurrence 2 (beyond the chime's window) and its own
    /// after-step shows occurrence 3, which then rings; its ring ends at once (dated from the occurrence) and shows
    /// occurrence 4. One update per step: the report adds none, since the fire that made it ran the step.
    @Test func aLateWakeOfAnActivityAlarmUpdatesItOncePerStep() async throws {
        try await withHarness { h in
            let p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(4).liveActivity(),
                                                     keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 100)
            #expect(await h.time.armed() == Self.t0.addingTimeInterval(120), "asleep until occurrence 4")
            await h.engine.cancel(p)
            let fired = (1 ... 3).map { k in
                AlarmEvent.fired(occurrence: k, at: Self.t0.addingTimeInterval(30 * Double(k)))
            }
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .liveActivity(.requested(id: "activity-1")), fired[0], fired[1],
                    .liveActivity(.updated), fired[2], .liveActivity(.updated), .ringing(occurrence: 3),
                    .liveActivity(.updated), .liveActivity(.ended)])
            #expect(h.activities.updates.map(\.phase)
                == [.waiting(next: Self.t0.addingTimeInterval(90), interval: .seconds(30), occurrence: 3, total: 4),
                    .ringing(since: Self.t0.addingTimeInterval(90)),
                    .waiting(next: Self.t0.addingTimeInterval(120), interval: .seconds(30), occurrence: 4, total: 4)])
        }
    }

    @Test func orphansEndAndDroppedActivitiesAreRequestedAgain() async throws {
        try await withHarness { h in
            let id: AlarmID = "la-dropped"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(5)).liveActivity(), keepAlive: false, criticalAlerts: false)
            await collect(&events, until: .liveActivity(.requested(id: "activity-1")))
            h.activities.set(active: ["ghost"])
            await h.engine.reconcile()
            #expect(await next(&events) == .liveActivity(.ended))
            #expect(await next(&events) == .liveActivity(.requested(id: "activity-2")))
            #expect(h.activities.ends == [.init(id: "ghost", phase: nil, dismissAfter: nil)])
            #expect(await h.engine.ticket(id)?.liveActivityID == "activity-2")
            await h.engine.reconcile()
            #expect(h.activities.requests.count == 2)
        }
    }

    @Test func keepAliveFollowsTheSceneAndTheNextFire() async throws {
        try await withHarness { h in
            let id: AlarmID = "keep"
            _ = try await h.engine.schedule(.countdown(id, .hours(1)), keepAlive: true, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown("plain", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(h.ringer.keepAliveCalls.isEmpty)
            await h.engine.setForeground(false)
            #expect(h.ringer.keepAliveCalls == [true])
            await h.engine.setForeground(false)
            await h.engine.setForeground(true)
            #expect(h.ringer.keepAliveCalls == [true, false])
            await h.engine.setForeground(false)
            await h.engine.cancel(id)
            #expect(h.ringer.keepAliveCalls == [true, false, true, false])
            let far: AlarmID = "far"
            _ = try await h.engine.schedule(.countdown(far, .hours(3)), keepAlive: true, criticalAlerts: false)
            #expect(h.ringer.keepAliveCalls.count == 4)
            h.time.advance(by: 3_600)
            await h.engine.setForeground(false)
            #expect(h.ringer.keepAliveCalls == [true, false, true, false, true])
            var events = await h.engine.events(of: far).makeAsyncIterator()
            h.time.advance(by: 2 * 3_600)
            // §6.4: a chime on rung D fired while the scene is not active leaves its sound to the notification (P4).
            await collect(&events, until: .fired(occurrence: 1, at: Harness.t0.addingTimeInterval(3 * 3_600)))
            #expect(await next(&events) == .completed)
            #expect(h.ringer.rings.isEmpty)
            #expect(h.ringer.keepAliveCalls.last == false)
            await h.engine.reconcile()
            #expect(h.ringer.keepAliveCalls.count == 6)
        }
    }
}
