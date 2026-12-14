import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// Corners of §6.1 and §4.6: one ringer voice, a ringer that fails, repeating and weekly deliveries discovered at
/// reconciliation, requests of a previous life, stops on recurring alarms, the clock backend's default.
@Suite struct EngineEdgeTests {
    static let t0 = Harness.t0

    @Test func aLaterFireTakesTheOnlyVoice() async throws {
        try await withHarness { h in
            let a: AlarmID = "a", b: AlarmID = "b"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var bEvents = await h.engine.events(of: b).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(b, .seconds(70)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&aEvents, until: .ringing(occurrence: 1))
            h.time.advance(by: 10)
            await collect(&bEvents, until: .ringing(occurrence: 1))
            #expect(await next(&aEvents) == .stopped(.nextOccurrence))
            #expect(await next(&aEvents) == .completed)
            #expect(h.ringer.rings.count == 2 && h.ringer.stops == 1)
            #expect(await h.engine.ring?.id == b)
        }
    }

    @Test func aRingerFailureIsReportedAndTheOneShotCompletes() async throws {
        try await withHarness { h in
            let id: AlarmID = "mute"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            h.ringer.failRings(with: PlainFailure(text: "no session"))
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
            #expect(await next(&events) == .failed(.backend("PlainFailure(text: \"no session\")")))
            #expect(await next(&events) == .completed)
            #expect(await h.engine.ring == nil)
        }
    }

    @Test func weeklyAndRepeatingDeliveriesAreDiscoveredOnce() async throws {
        try await withHarness { h in
            let w: AlarmID = "w", r: AlarmID = "r"
            var wEvents = await h.engine.events(of: w).makeAsyncIterator()
            var rEvents = await h.engine.events(of: r).makeAsyncIterator()
            _ = try await h.engine.schedule(.at(w, hour: 9, minute: 30).weekly(.friday, .monday), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.every(r, .minutes(2)), keepAlive: false, criticalAlerts: false)
            await collect(&wEvents, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 2)))
            await collect(&rEvents, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 1)))
            let friday = Fixtures.date(2026, 3, 27, 9, 30, in: Fixtures.rome)
            await h.engine.shutdown()
            h.notifications.state.modify { $0.delivered.append(("ztron.w.6.0", friday)) }
            h.notifications.state.modify { $0.delivered.append(("ztron.r.0.0", Self.t0.addingTimeInterval(241))) }
            h.time.advance(to: Self.t0.addingTimeInterval(1_900))
            let relaunched = h.relaunched()
            var global = await relaunched.events().makeAsyncIterator()
            await relaunched.activate()
            let first = await global.next()
            let second = await global.next()
            #expect(first?.id == w && first?.event == .fired(occurrence: 6, at: friday))
            #expect(second?.id == r && second?.event == .fired(occurrence: 2, at: Self.t0.addingTimeInterval(241)))
            #expect(h.notifications.delivered == ["ztron.w.6.0", "ztron.r.0.0"])
            #expect(await relaunched.ticket(w)?.nextFireDate == Fixtures.date(2026, 3, 30, 9, 30, in: Fixtures.rome))
            #expect(await relaunched.ticket(w)?.occurrences.count == 2)
            #expect(h.notifications.pending.contains("ztron.w.6.0") && h.notifications.pending.contains("ztron.r.0.0"))
            await relaunched.reconcile()
            _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
            let marker = await global.next()
            #expect(marker?.id == "marker")
            await relaunched.shutdown()
        }
    }

    @Test func requestsOfAPreviousLifeAreRemovedBeforeScheduling() async throws {
        try await withHarness { h in
            h.notifications.state.modify { state in
                state.delivered.append(("ztron.ghost.1.0", Self.t0))
                state.delivered.append(("ztron.other.1.0", Self.t0))
            }
            try await h.notifications.add([NotificationRequestSpec(identifier: "ztron.ghost.1.1", trigger: .at(Self.t0.addingTimeInterval(9)),
                                                                   title: "", body: "", threadIdentifier: "ztron.ghost", soundFileName: nil,
                                                                   critical: false, userInfo: [:])])
            _ = try await h.engine.schedule(.countdown("ghost", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(h.notifications.removals.first == ["ztron.ghost.1.0", "ztron.ghost.1.1"])
            #expect(h.notifications.delivered == ["ztron.other.1.0"] && h.notifications.pending == ["ztron.ghost.1.0"])
        }
    }

    @Test func stopOnRecurringAlarmsBeforeAndAfterTheLastOccurrence() async throws {
        try await withHarness { h in
            let id: AlarmID = "p"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.every(id, .minutes(1)).occurrences(2).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            await h.engine.stop(id)
            #expect(h.log.matching("notifications.remove").isEmpty)
            #expect(await h.engine.ticket(id)?.occurrences.count == 2)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            h.time.advance(by: 59)
            #expect(await next(&events) == .stopped(.nextOccurrence))
            h.time.advance(by: 1)
            await collect(&events, until: .ringing(occurrence: 2))
            await h.engine.stop(id)
            #expect(await next(&events) == .stopped(.host))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.notifications.pending.isEmpty)
        }
    }

    @Test func stopRemovesTheDueBurstButKeepsStandingTriggers() async throws {
        try await withHarness { h in
            let w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.at(w, hour: 9, minute: 30).weekly(.friday).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            h.time.advance(to: Fixtures.date(2026, 3, 27, 9, 30, in: Fixtures.rome))
            await collect(&events, until: .ringing(occurrence: 6))
            await h.engine.stop(w)
            #expect(await next(&events) == .stopped(.host))
            #expect(h.notifications.pending == ["ztron.w.6.0"] && !h.notifications.removed.contains("ztron.w.6.0"))
            #expect(await h.engine.ticket(w)?.nextFireDate == Fixtures.date(2026, 4, 3, 9, 30, in: Fixtures.rome))
        }
        let h = Harness()
        defer { h.remove() }
        await h.engine.activate()
        let p: AlarmID = "p"
        _ = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(4), keepAlive: false, criticalAlerts: false)
        await h.engine.shutdown()
        h.time.advance(by: 35)
        // Occurrence 1 came due 5 s ago (its notification rang) and the fire loop never fired it: the stop counts it as
        // fired (I-6) instead of leaving it for the loop to ring after the stop.
        var events = await h.engine.events(of: p).makeAsyncIterator()
        await h.engine.stop(p)
        #expect(h.notifications.removals.first == ["ztron.p.1.0"])
        #expect(h.notifications.pending == ["ztron.p.2.0", "ztron.p.3.0", "ztron.p.4.0"])
        #expect(await h.engine.ticket(p)?.occurrences.count == 3)
        await h.engine.cancel(p)
        #expect(await collect(&events, until: .cancelled)
            == [.fired(occurrence: 1, at: Self.t0.addingTimeInterval(30)), .stopped(.host)])
    }

    @Test func aUserStopOfAnUnfiredDueClockAlarmCountsAsItsFire() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .alarmKit, authorization: .authorized)
        await h.engine.activate()
        let id: AlarmID = "k"
        _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
        var events = await h.engine.events(of: id).makeAsyncIterator()
        await h.engine.shutdown()
        h.time.advance(by: 70)
        var late = await h.engine.events(of: id).makeAsyncIterator()
        await h.engine.userRemovedFromClock(at: 0)
        let ended = await events.next()
        #expect(ended == nil)
        #expect(await next(&late) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
        #expect(await next(&late) == .stopped(.user))
        #expect(await next(&late) == .completed)
        #expect(await late.next() == nil)
        #expect(await h.engine.tickets.isEmpty)
    }

    @Test func clockBackendsListNothingByDefault() async {
        struct Minimal: ClockBackend {
            var rung: DeliveryRung? { get async { nil } }
            func authorization() async -> Authorization.Status { .unavailable }
            func requestAuthorization() async -> Authorization.Status { .unavailable }
            func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {}
            func cancel(_ id: AlarmID) throws {}
            func stop(_ id: AlarmID) throws {}
            var updates: AsyncStream<ClockBackendUpdate> { AsyncStream { $0.finish() } }
        }
        #expect(await Minimal().scheduledIDs() == nil)
    }
}
