import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// §6.4 while the scene is not active (R-07, T-ENG-2): a chime on a notification rung leaves its one sound to the
/// system's notification; an alarm-grade alarm and a rung E chime ring as they do in the foreground.
@Suite struct EngineBackgroundTests {
    static let t0 = Harness.t0

    @Test func backgroundChimeOnANotificationRungDoesNotRing() async throws {
        try await withHarness { h in
            let id: AlarmID = "bg-chime"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(id, .seconds(5)), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .notification && ticket.delivery.burstCount == 1)
            await h.engine.setForeground(false)
            let fire = Self.t0.addingTimeInterval(5)
            h.time.advance(to: fire)
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(h.ringer.rings.isEmpty && h.ringer.stops == 0)
            #expect(await h.engine.ticket(id) == nil)
        }
    }

    @Test func backgroundPeriodicChimeShowsItsNextOccurrence() async throws {
        try await withHarness { h in
            let id: AlarmID = "bg-periodic"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(id, .seconds(30)).occurrences(2).liveActivity(), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .notification)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            guard case .liveActivity(.requested) = await next(&events) else {
                Issue.record("the activity is requested at schedule time")
                return
            }
            await h.engine.setForeground(false)
            let fire = Self.t0.addingTimeInterval(30)
            h.time.advance(to: fire)
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .liveActivity(.updated))
            #expect(h.ringer.rings.isEmpty)
            #expect(await h.engine.ticket(id)?.nextFireDate == Self.t0.addingTimeInterval(60))
        }
    }

    /// A chime that the scene's background leaves to its notification's sound is not rung E's to ring, so a stop of
    /// the periodic `p` finds nothing ringing: no `.stopped`, whether it lands while the fire tops up (parked in
    /// `pendingIdentifiers`, `.fired` already out) or after the fire. `p` keeps its next occurrence.
    @Test(arguments: [true, false]) func aStopOfABackgroundChimeFindsNothingRinging(whileItFires: Bool) async throws {
        try await withHarness { h in
            let p: AlarmID = "p"
            var events = await h.engine.events(of: p).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(2), keepAlive: false,
                                                     criticalAlerts: false)
            await h.engine.setForeground(false)
            let first = Self.t0.addingTimeInterval(30)
            if whileItFires {
                await h.parkTheLoop(at: first)
                await h.engine.stop(p)
                h.notifications.pendingGate.open()
            } else {
                h.time.advance(to: first)
                #expect(await h.time.armed() == first.addingTimeInterval(30), "the fire is over")
                await h.engine.stop(p)
            }
            #expect(await h.time.armed() == first.addingTimeInterval(30), "asleep until occurrence 2")
            await h.engine.cancel(p)
            #expect(await collect(&events, until: .cancelled)
                == [.scheduled(ticket.delivery), .fired(occurrence: 1, at: first)])
            #expect(h.ringer.rings.isEmpty && h.ringer.stops == 0)
        }
    }

    @Test func backgroundAlarmGradeOnANotificationRungRings() async throws {
        try await withHarness { h in
            let id: AlarmID = "bg-alarm"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .seconds(5)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            await h.engine.setForeground(false)
            let fire = Self.t0.addingTimeInterval(5)
            h.time.advance(to: fire)
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.ringer.rings == [.init(asset: .system, loop: true, ducking: true)])
        }
    }

    @Test func backgroundChimeOnRungERings() async throws {
        try await withHarness { h in
            h.notifications.set(.nothing)
            let id: AlarmID = "bg-e"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(id, .seconds(5)), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .inProcessOnly)
            await h.engine.setForeground(false)
            let fire = Self.t0.addingTimeInterval(5)
            h.time.advance(to: fire)
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(h.ringer.rings == [.init(asset: .system, loop: false, ducking: false)])
        }
    }
}
