import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-ENG-1 (R-02), T-ENG-2 (R-07), T-ENG-3 (R-14), T-ENG-7 (R-24) and the §6.1/§6.2 semantics of `Engine`.
@Suite struct EngineTests {
    static let t0 = Harness.t0

    @Test func scheduleFireRingTimeout() async throws {
        try await withHarness { h in
            let id: AlarmID = "pasta"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let alarm = Alarm.countdown(id, .minutes(10)).ringsUntilStopped(timeout: .seconds(10)).titled("Pasta").subtitled("al dente")
            let ticket = try await h.engine.schedule(alarm, keepAlive: false, criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(600)
            #expect(ticket.id == id && ticket.alarm == alarm && ticket.scheduledAt == Self.t0 && ticket.liveActivityID == nil)
            #expect(ticket.nextFireDate == fire && ticket.occurrences == [fire])
            #expect(ticket.delivery == Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 5, materialized: 1))
            #expect(await next(&events) == .scheduled(ticket.delivery))
            let identifiers = (0 ..< 5).map { "ztron.pasta.1.\($0)" }
            #expect(h.notifications.pending == identifiers)
            for (k, spec) in h.notifications.pendingSpecs.enumerated() {
                #expect(spec.trigger == .at(fire.addingTimeInterval(Double(k) * 2)))
                #expect(spec.title == "Pasta" && spec.body == "al dente" && spec.threadIdentifier == "ztron.pasta")
                #expect(spec.soundFileName == nil && !spec.critical)
                #expect(spec.userInfo == ["ztron.id": "pasta", "ztron.occurrence": "1", "ztron.burst": "\(k)"])
            }
            #expect(await h.engine.ticket(id) == ticket)
            #expect(await h.engine.tickets == [ticket])
            #expect(await h.time.armed() == fire)
            h.notifications.deliver("ztron.pasta.1.0", at: fire)
            h.time.advance(to: fire)
            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.ringer.rings == [.init(asset: .system, loop: true, ducking: true)])
            #expect(await h.time.armed() == fire.addingTimeInterval(10))
            h.time.advance(to: fire.addingTimeInterval(10))
            #expect(await next(&events) == .stopped(.timeout))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.ringer.stops == 1 && h.notifications.removed == Set(identifiers.dropFirst()))
            #expect(h.notifications.pending.isEmpty && h.notifications.delivered == ["ztron.pasta.1.0"])
            #expect(await h.engine.ticket(id) == nil)
            #expect(h.store.load().registry.alarms.isEmpty)
        }
    }

    @Test func stopSilencesAndCompletesAOneShot() async throws {
        try await withHarness { h in
            let id: AlarmID = "stop"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .seconds(30)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(30)
            #expect(await h.time.armed() == fire)
            h.time.advance(to: fire)
            #expect(await next(&events) == .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 8, materialized: 1)))
            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            h.log.clear()
            await h.engine.stop(id)
            #expect(h.log.all.first?.hasPrefix("notifications.remove(") == true)
            #expect(await next(&events) == .stopped(.host))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.ringer.stops == 1 && h.notifications.pending.isEmpty)
            #expect(await h.engine.tickets.isEmpty)
            await h.engine.stop(id)
            #expect(h.ringer.stops == 1)
        }
    }

    @Test func chimeRingsOnceAndCompletesAfterItsSound() async throws {
        try await withHarness { h in
            let id: AlarmID = "chime"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let sound = Harness.pcm()
            let ticket = try await h.engine.schedule(.countdown(id, .seconds(5)).sound(sound), keepAlive: false, criticalAlerts: false)
            guard case .prepared(let asset) = ticket.alarm.sound else { Issue.record("a pcm sound is reported as prepared"); return }
            #expect(asset.duration == .seconds(0.1) && ticket.delivery.burstCount == 1)
            #expect(h.notifications.pendingSpecs.map(\.soundFileName) == [asset.notificationFileName])
            #expect(await next(&events) == .scheduled(ticket.delivery))
            let fire = Self.t0.addingTimeInterval(5)
            h.time.advance(to: fire)
            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.ringer.rings == [.init(asset: asset, loop: false, ducking: false)])
            #expect(await h.time.armed() == fire.addingTimeInterval(0.1))
            h.time.advance(to: fire.addingTimeInterval(0.1))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
        }
    }

    @Test func lateFiresOnlyReportTheFire() async throws {
        try await withHarness { h in
            let a: AlarmID = "late-alarm", c: AlarmID = "late-chime", w: AlarmID = "within"
            var alarmEvents = await h.engine.events(of: a).makeAsyncIterator()
            var chimeEvents = await h.engine.events(of: c).makeAsyncIterator()
            var withinEvents = await h.engine.events(of: w).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(60)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(c, .seconds(60)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(w, .seconds(60)), keepAlive: false, criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(60)
            h.time.advance(to: fire.addingTimeInterval(31))
            await collect(&alarmEvents, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&alarmEvents) == .completed)
            await collect(&chimeEvents, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&chimeEvents) == .completed)
            await collect(&withinEvents, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&withinEvents) == .completed)
            #expect(h.ringer.rings.isEmpty)
        }
        try await withHarness { h in
            let id: AlarmID = "just-in-time"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .seconds(60)), keepAlive: false, criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(60)
            h.time.advance(to: fire.addingTimeInterval(30))
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.ringer.rings.count == 1)
        }
    }

    @Test func cancelIssuesTheRemovalBeforeAnyOtherHop() async throws {
        try await withHarness { h in
            let d: AlarmID = "on-d", a: AlarmID = "on-a"
            var events = await h.engine.events(of: d).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(d, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            h.log.clear()
            await h.engine.cancel(d)
            #expect(h.log.all.first == "notifications.remove(\((0 ..< 8).map { "ztron.on-d.1.\($0)" }))")
            #expect(await next(&events) == .cancelled)
            #expect(await events.next() == nil)
            #expect(h.notifications.pending.isEmpty && h.ringer.stops == 0)
            let before = h.log.all.count
            await h.engine.cancel(d)
            #expect(h.log.all.count == before)
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(h.clock.held.keys.contains(a))
            h.log.clear()
            await h.engine.cancel(a)
            #expect(h.log.all.first == "clock.cancel(on-a)" && h.clock.held.isEmpty)
        }
    }

    @Test func cancelAllAndCancelDuringARing() async throws {
        try await withHarness { h in
            let one: AlarmID = "one", two: AlarmID = "two"
            var global = await h.engine.events().makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(one, .seconds(10)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(two, .minutes(10)), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 10)
            await collect(&global, until: .ringing(occurrence: 1), of: one)
            await h.engine.cancelAll()
            let seen = await collect(&global, until: .cancelled, of: two)
            #expect(seen.map(\.event) == [.stopped(.host), .cancelled])
            #expect(h.ringer.stops == 1 && h.notifications.pending.isEmpty)
            #expect(await h.engine.tickets.isEmpty)
            await h.engine.cancelAll()
        }
    }

    @Test func reschedulingReplaces() async throws {
        try await withHarness { h in
            let id: AlarmID = "pasta"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            var global = await h.engine.events().makeAsyncIterator()
            let first = try await h.engine.schedule(.countdown(id, .minutes(10)), keepAlive: false, criticalAlerts: false)
            let second = try await h.engine.schedule(.countdown(id, .minutes(20)).titled("Later"), keepAlive: false, criticalAlerts: false)
            #expect(await next(&events) == .scheduled(first.delivery))
            #expect(await next(&events) == .cancelled)
            #expect(await next(&events) == .scheduled(second.delivery))
            let pairs = await collect(&global, until: .cancelled, of: id)
            #expect(pairs.map(\.event) == [.scheduled(first.delivery)])
            let replaced = await global.next()
            #expect(replaced?.id == id && replaced?.event == .scheduled(second.delivery))
            #expect(h.notifications.pending == ["ztron.pasta.1.0"])
            #expect(h.notifications.spec("ztron.pasta.1.0")?.trigger == .at(Self.t0.addingTimeInterval(1_200)))
            #expect(await h.engine.tickets.map(\.alarm.title) == ["Later"])
            h.time.advance(by: 1_200)
            #expect(await next(&events) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(1_200)))
        }
    }

    @Test func failuresAreThrownAndEmitted() async throws {
        try await withHarness(activate: false) { h in
            let id: AlarmID = "early"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            await #expect(throws: AlarmError.notActivated) {
                try await h.engine.schedule(.countdown(id, .minutes(1)), keepAlive: false, criticalAlerts: false)
            }
            #expect(await next(&events) == .failed(.notActivated))
            #expect(await h.engine.isActivated == false)
        }
        try await withHarness { h in
            let past = Self.t0.addingTimeInterval(-60)
            await #expect(throws: AlarmError.pastDate(past)) {
                try await h.engine.schedule(.at("past", past), keepAlive: false, criticalAlerts: false)
            }
            await #expect(throws: AlarmError.pastDate(past)) {
                try await h.engine.schedule(.every("ended", .minutes(1)).ending(at: past), keepAlive: false, criticalAlerts: false)
            }
            await #expect(throws: AlarmError.pastDate(Self.t0)) {
                try await h.engine.schedule(.every("spent", .seconds(1)).starting(at: past).occurrences(3), keepAlive: false, criticalAlerts: false)
            }
            let junk = h.root.appendingPathComponent("junk.wav")
            try Data(repeating: 0x5A, count: 128).write(to: junk)
            let error = await #expect(throws: AlarmError.self) {
                try await h.engine.schedule(.countdown("junk", .minutes(1)).sound(.file(junk)), keepAlive: false, criticalAlerts: false)
            }
            guard case .soundUnreadable? = error else { Issue.record("expected soundUnreadable, got \(String(describing: error))"); return }
            #expect(await h.engine.tickets.isEmpty && h.notifications.pending.isEmpty)
            await h.engine.stop("nobody")
            await h.engine.cancel("nobody")
            #expect(h.log.matching("notifications.remove").isEmpty)
            #expect(await h.engine.ticket("nobody") == nil)
            await h.engine.shutdown()
            await #expect(throws: AlarmError.notActivated) {
                try await h.engine.schedule(.countdown("after", .minutes(1)), keepAlive: false, criticalAlerts: false)
            }
        }
    }

    @Test func activationIsIdempotentAndStreamsUnsubscribeOnTermination() async throws {
        try await withHarness { h in
            await h.engine.activate()
            #expect(h.log.matching("notifications.registerCategories").count == 1)
            let id: AlarmID = "watched"
            let consumer = Task {
                var count = 0
                for await _ in await h.engine.events(of: id) { count += 1 }
                return count
            }
            let globalConsumer = Task { for await _ in await h.engine.events() {} }
            let audibilityConsumer = Task { for await _ in await h.engine.audibility() {} }
            var ticks = 0
            while await h.engine.subscriberCount(of: id) < 3, ticks < 10_000 { ticks += 1; await Task.yield() }
            let subscribed = await h.engine.subscriberCount(of: id)
            #expect(subscribed == 3)
            consumer.cancel()
            globalConsumer.cancel()
            audibilityConsumer.cancel()
            let consumed = await consumer.value
            #expect(consumed == 0)
            await globalConsumer.value
            await audibilityConsumer.value
            ticks = 0
            while await h.engine.subscriberCount(of: id) > 0, ticks < 10_000 { ticks += 1; await Task.yield() }
            let remaining = await h.engine.subscriberCount(of: id)
            #expect(remaining == 0)
        }
    }

    @Test func audibilityIsProbedOnDemandAndAfterEverySchedule() async throws {
        try await withHarness { h in
            var values = await h.engine.audibility().makeAsyncIterator()
            let silent = Audibility(silentMode: .on, focus: .active, probedAt: Self.t0)
            h.probe.set(silent)
            #expect(await h.engine.probeAudibility() == silent)
            #expect(await values.next() == silent)
            _ = try await h.engine.schedule(.countdown("a", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(await values.next() == silent)
            let probes = h.probe.probes
            await h.engine.reconcile()
            #expect(h.probe.probes == probes + 1)
            let audible = Audibility(silentMode: .off, focus: .inactive, probedAt: Self.t0)
            h.probe.set(audible)
            await h.engine.reconcile()
            #expect(await values.next() == audible)
        }
    }
}
