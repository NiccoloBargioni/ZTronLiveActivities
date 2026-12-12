import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-ENG-5 (SPEC R-06, D-6, D-7): periodic materialisation, top-ups, the repeating trigger, the budget interplay.
@Suite struct EnginePeriodicTests {
    static let t0 = Harness.t0

    @Test func boundedShortIntervalsAreOneShotsToppedUpAtEveryFire() async throws {
        try await withHarness { h in
            let id: AlarmID = "trainer"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(id, .seconds(30)).occurrences(5).sound(Harness.pcm()), keepAlive: false, criticalAlerts: false)
            let dates = (1 ... 5).map { Self.t0.addingTimeInterval(Double($0) * 30) }
            #expect(ticket.occurrences == dates && ticket.nextFireDate == dates[0])
            #expect(ticket.delivery.materializedOccurrences == 5 && ticket.delivery.burstCount == 1 && ticket.delivery.rung == .notification)
            #expect(h.notifications.pending == (1 ... 5).map { "ztron.trainer.\($0).0" })
            #expect(h.notifications.pendingSpecs.map(\.trigger) == dates.map { .at($0) })
            #expect(await next(&events) == .scheduled(ticket.delivery))
            h.time.advance(to: dates[0])
            #expect(await next(&events) == .fired(occurrence: 1, at: dates[0]))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.notifications.pending == (2 ... 5).map { "ztron.trainer.\($0).0" })
            #expect(h.notifications.removed.contains("ztron.trainer.1.0"))
            #expect(await h.engine.ticket(id)?.occurrences == Array(dates[1...]))
            #expect(await h.engine.ticket(id)?.delivery.materializedOccurrences == 4)
            for k in 2 ... 5 {
                h.time.advance(to: dates[k - 1])
                await collect(&events, until: .ringing(occurrence: k))
            }
            #expect(h.ringer.rings.count == 5 && h.ringer.rings.allSatisfy { !$0.loop && !$0.ducking })
            h.time.advance(by: 0.1)
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.notifications.pending.isEmpty)
        }
    }

    @Test func unboundedFromNowUsesOneRepeatingTrigger() async throws {
        try await withHarness { h in
            let id: AlarmID = "rep"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(id, .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(h.notifications.pending == ["ztron.rep.0.0"])
            #expect(h.notifications.spec("ztron.rep.0.0")?.trigger == .repeating(every: .minutes(1)))
            #expect(h.notifications.spec("ztron.rep.0.0")?.userInfo["ztron.occurrence"] == "0")
            #expect(ticket.occurrences.count == 24 && ticket.delivery.materializedOccurrences == 1 && ticket.delivery.burstCount == 1)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            h.time.advance(by: 60)
            #expect(await next(&events) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.notifications.pending == ["ztron.rep.0.0"] && h.notifications.added.count == 1)
            #expect(await h.engine.ticket(id)?.occurrences == (2 ... 25).map { Self.t0.addingTimeInterval(Double($0) * 60) })
            #expect(await h.engine.ticket(id)?.delivery.materializedOccurrences == 1)
        }
    }

    @Test func futureOriginAlignsTheRepeatingTriggerAtAnOnTimeFire() async throws {
        try await withHarness { h in
            let id: AlarmID = "al"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let from = Self.t0.addingTimeInterval(300)
            let ticket = try await h.engine.schedule(.every(id, .minutes(1)).starting(at: from), keepAlive: false, criticalAlerts: false)
            #expect(h.notifications.pending == (1 ... 24).map { "ztron.al.\($0).0" } && ticket.delivery.materializedOccurrences == 24)
            #expect(ticket.occurrences == (1 ... 24).map { from.addingTimeInterval(Double($0) * 60) })
            h.time.advance(to: from.addingTimeInterval(60))
            await collect(&events, until: .ringing(occurrence: 1))
            #expect(h.notifications.pending == ["ztron.al.0.0"])
            #expect(h.notifications.added.last?.trigger == .repeating(every: .minutes(1)))
            let log = h.log.all
            let added = log.firstIndex { $0 == "notifications.add([\"ztron.al.0.0\"])" }
            let removed = log.lastIndex { $0.hasPrefix("notifications.remove([\"ztron.al.1.0\"") }
            #expect(added != nil && removed != nil && (added ?? 0) < (removed ?? 0))
            #expect(await h.engine.ticket(id)?.delivery.materializedOccurrences == 1)
        }
        try await withHarness { h in
            let id: AlarmID = "late"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let from = Self.t0.addingTimeInterval(300)
            _ = try await h.engine.schedule(.every(id, .minutes(1)).starting(at: from), keepAlive: false, criticalAlerts: false)
            h.time.advance(to: from.addingTimeInterval(91))
            await collect(&events, until: .fired(occurrence: 1, at: from.addingTimeInterval(60)))
            #expect(h.notifications.pending == (2 ... 25).map { "ztron.late.\($0).0" })
            #expect(h.ringer.rings.isEmpty)
        }
    }

    @Test func reconciliationTopsUpAndLeavesRepeatingModeWhenTheTriggerIsLost() async throws {
        try await withHarness { h in
            let id: AlarmID = "rep"
            _ = try await h.engine.schedule(.every(id, .minutes(1)), keepAlive: false, criticalAlerts: false)
            h.notifications.drop(["ztron.rep.0.0"])
            await h.engine.reconcile()
            #expect(h.notifications.pending == (1 ... 24).map { "ztron.rep.\($0).0" })
            #expect(await h.engine.ticket(id)?.delivery.materializedOccurrences == 24)
            var events = await h.engine.events(of: id).makeAsyncIterator()
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            #expect(h.notifications.pending == ["ztron.rep.0.0"])
            let bounded: AlarmID = "bounded"
            _ = try await h.engine.schedule(.every(bounded, .seconds(30)).occurrences(10), keepAlive: false, criticalAlerts: false)
            h.notifications.drop(["ztron.bounded.3.0", "ztron.bounded.7.0"])
            let added = h.notifications.added.count
            await h.engine.reconcile()
            #expect(h.notifications.added.count == added + 2 && h.notifications.pending.contains("ztron.bounded.3.0"))
            #expect(Set(h.notifications.pending).count == 11)
        }
    }

    @Test func alarmGradePeriodicRingsUntilTheNextOccurrenceAndKeepsItsFutureOnStop() async throws {
        try await withHarness { h in
            let id: AlarmID = "x"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(id, .seconds(60)).occurrences(3).ringsUntilStopped(timeout: .minutes(2)), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.burstCount == 1 && h.notifications.pending.count == 3)
            let first = Self.t0.addingTimeInterval(60)
            h.time.advance(to: first)
            await collect(&events, until: .ringing(occurrence: 1))
            #expect(h.ringer.rings == [.init(asset: .system, loop: true, ducking: true)])
            #expect(await h.time.armed() == first.addingTimeInterval(59))
            h.time.advance(to: first.addingTimeInterval(59))
            #expect(await next(&events) == .stopped(.nextOccurrence))
            h.time.advance(to: first.addingTimeInterval(60))
            await collect(&events, until: .ringing(occurrence: 2))
            await h.engine.stop(id)
            #expect(await next(&events) == .stopped(.host))
            #expect(await h.engine.ticket(id)?.nextFireDate == first.addingTimeInterval(120))
            #expect(h.notifications.pending == ["ztron.x.3.0"] && h.ringer.stops == 2)
            h.time.advance(to: first.addingTimeInterval(120))
            await collect(&events, until: .ringing(occurrence: 3))
            #expect(await h.time.armed() == first.addingTimeInterval(240))
            h.time.advance(to: first.addingTimeInterval(240))
            #expect(await next(&events) == .stopped(.timeout))
            #expect(await next(&events) == .completed)
        }
    }

    @Test func burstsShrinkBeforeLookAheadsAndGrowBackOnCancel() async throws {
        try await withHarness { h in
            _ = try await h.engine.schedule(.every("look", .minutes(1)).occurrences(30), keepAlive: false, criticalAlerts: false)
            for n in 1 ... 5 {
                _ = try await h.engine.schedule(.countdown(AlarmID("burst\(n)"), .minutes(Double(n))).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            }
            let pending = h.notifications.pending
            #expect(pending.count == 56 && pending.filter { $0.hasPrefix("ztron.look.") }.count == 24)
            let tickets = await h.engine.tickets
            #expect(tickets.filter { $0.id != "look" }.map(\.delivery.burstCount).sorted() == [1, 7, 8, 8, 8])
            await h.engine.cancel("look")
            #expect(h.notifications.pending.count == 40)
            #expect(await h.engine.tickets.allSatisfy { $0.delivery.burstCount == 8 })
        }
    }

    @Test func budgetExhaustionThrowsAndFreesOnCancel() async throws {
        try await withHarness { h in
            for n in 1 ... 56 {
                _ = try await h.engine.schedule(.countdown(AlarmID("c\(n)"), .minutes(Double(n))), keepAlive: false, criticalAlerts: false)
            }
            #expect(h.notifications.pending.count == 56)
            var events = await h.engine.events(of: "c57").makeAsyncIterator()
            await #expect(throws: AlarmError.budgetExhausted(remaining: 0)) {
                try await h.engine.schedule(.countdown("c57", .minutes(57)), keepAlive: false, criticalAlerts: false)
            }
            #expect(await next(&events) == .failed(.budgetExhausted(remaining: 0)))
            #expect(h.notifications.pending.count == 56)
            await h.engine.cancel("c1")
            let ticket = try await h.engine.schedule(.countdown("c57", .minutes(57)), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.burstCount == 1 && h.notifications.pending.count == 56)
        }
    }
}
