import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-LAD-2 and T-LAD-3 (SPEC R-16, D-5): degradation at materialisation and the rungs the engine lands on.
@Suite struct LadderEngineTests {
    static let t0 = Harness.t0

    @Test func alarmLimitReachedFallsToTheNotificationRung() async throws {
        try await withHarness { h in
            let id: AlarmID = "limited"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            h.clock.state.modify { $0.scheduleFailure = AlarmError.alarmLimitReached }
            let ticket = try await h.engine.schedule(.countdown(id, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(await next(&events) == .degraded(from: .alarmKit, to: .notification, reason: "alarmLimitReached"))
            #expect(await next(&events) == .scheduled(ticket.delivery))
            #expect(ticket.delivery.rung == .notification && ticket.delivery.burstCount == 8)
            #expect(h.notifications.pending.count == 8 && h.clock.held.isEmpty)
            #expect(h.store.load().registry.alarms[0].alarmKitID == nil)
        }
    }

    @Test func everyRungMayFailDownToE() async throws {
        try await withHarness { h in
            let id: AlarmID = "down"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            h.clock.state.modify { $0.scheduleFailure = AlarmError.backend("alarmkit down") }
            h.notifications.failAdds(with: PlainFailure(text: "center down"))
            let ticket = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            #expect(await next(&events) == .degraded(from: .alarmKit, to: .notification, reason: "backend(\"alarmkit down\")"))
            #expect(await next(&events) == .degraded(from: .notification, to: .inProcessOnly, reason: "backend(\"PlainFailure(text: \\\"center down\\\")\")"))
            #expect(await next(&events) == .scheduled(ticket.delivery))
            #expect(ticket.delivery == Ladder.delivery(rung: .inProcessOnly, authorization: .notificationsOnly, asset: .system, burstCount: 0, materialized: 0))
            #expect(h.notifications.pending.isEmpty && h.clock.held.isEmpty)
            h.time.advance(by: 60)
            #expect(await next(&events) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
            #expect(await next(&events) == .ringing(occurrence: 1))
        }
    }

    @Test func budgetExhaustionIsNotADegradation() async throws {
        try await withHarness { h in
            for n in 1 ... 56 {
                _ = try await h.engine.schedule(.countdown(AlarmID("c\(n)"), .minutes(Double(n))), keepAlive: false, criticalAlerts: false)
            }
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            h.clock.state.modify { $0.scheduleFailure = AlarmError.alarmLimitReached }
            let id: AlarmID = "full"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            await #expect(throws: AlarmError.budgetExhausted(remaining: 0)) {
                try await h.engine.schedule(.countdown(id, .minutes(90)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            }
            #expect(await next(&events) == .degraded(from: .alarmKit, to: .notification, reason: "alarmLimitReached"))
            #expect(await next(&events) == .failed(.budgetExhausted(remaining: 0)))
            #expect(await h.engine.ticket(id) == nil)
        }
    }

    @Test func nothingPermittedGivesTheInProcessRung() async throws {
        try await withHarness { h in
            h.notifications.set(.nothing)
            let id: AlarmID = "e"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(id, .seconds(30)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: true)
            #expect(ticket.delivery == Ladder.delivery(rung: .inProcessOnly, authorization: .nothing, asset: .system, burstCount: 0, materialized: 0))
            #expect(await next(&events) == .scheduled(ticket.delivery))
            #expect(h.log.matching("notifications.add").isEmpty && h.notifications.pending.isEmpty)
            h.time.advance(by: 30)
            #expect(await next(&events) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(30)))
            #expect(await next(&events) == .ringing(occurrence: 1))
            h.time.advance(by: 10)
            #expect(await next(&events) == .stopped(.timeout))
            #expect(await next(&events) == .completed)
        }
    }

    @Test func criticalRungNeedsTheModeAndTheEntitlement() async throws {
        try await withHarness { h in
            h.notifications.set(.criticalOnly)
            let critical = try await h.engine.schedule(.countdown("crit", .minutes(1)).sound(Harness.pcm()), keepAlive: false, criticalAlerts: true)
            #expect(critical.delivery.rung == .criticalNotification && critical.delivery.breaksThroughSilentMode)
            #expect(h.notifications.spec("ztron.crit.1.0")?.critical == true)
            #expect(h.notifications.spec("ztron.crit.1.0")?.soundFileName?.hasPrefix("ztron-") == true)
            let plain = try await h.engine.schedule(.countdown("plain", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(plain.delivery.rung == .notification && h.notifications.spec("ztron.plain.1.0")?.critical == false)
            h.notifications.set(.notificationsOnly)
            let unentitled = try await h.engine.schedule(.countdown("none", .minutes(1)), keepAlive: false, criticalAlerts: true)
            #expect(unentitled.delivery.rung == .notification)
        }
    }

    @Test func privateClockRungTakesAlarmGradeOneShotsAtMinutePrecision() async throws {
        try await withHarness { h in
            h.clock.set(rung: .privateClock, authorization: .unavailable)
            let b = try await h.engine.schedule(.countdown("b", .minutes(3)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(b.delivery.rung == .privateClock && b.delivery.precision == .minutes(1) && !b.delivery.customSoundInBackground)
            #expect(h.clock.held["b"]?.delivery.rung == .privateClock && h.clock.held["b"]?.alarmKitID == nil)
            #expect(h.clock.sounds["b"] == .system)
            let chime = try await h.engine.schedule(.countdown("chime", .minutes(3)), keepAlive: false, criticalAlerts: false)
            #expect(chime.delivery.rung == .notification)
            let periodic = try await h.engine.schedule(.every("p", .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(periodic.delivery.rung == .notification)
            let weekly = try await h.engine.schedule(.at("w", hour: 6, minute: 0).weekly(.monday).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(weekly.delivery.rung == .privateClock && weekly.delivery.materializedOccurrences == 1)
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a = try await h.engine.schedule(.at("a", hour: 6, minute: 0).weekly(.monday, .thursday).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(a.delivery.rung == .alarmKit && a.delivery.materializedOccurrences == 2 && a.occurrences.count == 2)
            #expect(h.clock.held["a"]?.alarmKitID == AlarmID("a").alarmKitUUID)
            await h.engine.stop("a")
            #expect(h.clock.stopped == ["a"] && h.clock.held["a"] != nil)
            #expect(await h.engine.ticket("a") != nil)
            await h.engine.stop("b")
            #expect(h.clock.cancelled == ["b"] && h.clock.held["b"] == nil)
            #expect(await h.engine.ticket("b") == nil)
        }
    }
}
