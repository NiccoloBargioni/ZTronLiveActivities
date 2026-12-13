#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-SYS-4 (R-07): keep-alive runs only while the scene is not active and a `keepAlive` alarm fires within 2 h; a chime
/// on rung D fired while the engine believes the scene is not active emits `.fired` without `.ringing` (§6.4).
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SystemBackgroundTests {
    @Test func keepAliveFollowsTheHorizonAndTheScene() async throws {
        try await withSystemHarness { h in
            #expect(h.services.manifest.hasAudioBackgroundMode)
            let far: AlarmID = "far"
            _ = try await h.schedule(.countdown(far, .hours(3)), keepAlive: true)
            await h.engine.setForeground(false)
            #expect(await h.services.ringer.isKeepingAlive == false)
            let near: AlarmID = "near"
            _ = try await h.schedule(.countdown(near, .minutes(30)), keepAlive: true)
            #expect(await h.services.ringer.isKeepingAlive)
            await h.engine.setForeground(true)
            #expect(await h.services.ringer.isKeepingAlive == false)
            await h.engine.setForeground(false)
            #expect(await h.services.ringer.isKeepingAlive)
            await h.engine.cancel(near)
            #expect(await h.services.ringer.isKeepingAlive == false)
            await h.engine.setForeground(true)
        }
    }

    @Test func backgroundChimeOnRungDFiresWithoutRinging() async throws {
        try await withSystemHarness { h in
            let id: AlarmID = "bg-chime"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .seconds(2)).titled("Chime"))
            #expect(ticket.delivery.rung == .notification && ticket.delivery.burstCount == 1)
            await h.engine.setForeground(false)
            let fire = ticket.scheduledAt.addingTimeInterval(2)
            await collect(&events, until: .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(await h.services.ringer.isRinging == false)
            await h.engine.setForeground(true)
        }
    }
}
#endif
