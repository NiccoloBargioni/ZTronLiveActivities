#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// SPEC §6.2 through the public value, inside the test host with notifications granted: `reconcile()` re-materialises
/// a request removed behind the engine's back (§4.6 step 3), `stop(_:)` completes a one-shot that has not fired,
/// `cancelAll()` cancels the rest, `authorization` reads what the engine reads, and asking the notification center
/// again once it granted does not prompt (§6.3).
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct CenterSurfaceTests {
    @Test func reconcileStopAndCancelAllReachTheEngine() async throws {
        try await withSystemHarness { h in
            let center = h.center
            let once: AlarmID = "surface-once", weekly: AlarmID = "surface-weekly"
            var onceEvents = await h.engine.events(of: once).makeAsyncIterator()
            var weeklyEvents = await h.engine.events(of: weekly).makeAsyncIterator()
            let onceTicket = try await h.schedule(.countdown(once, .minutes(30)).titled("Once"))
            let weeklyTicket = try await h.schedule(.at(weekly, hour: 7, minute: 30).weekly(.monday, .friday).titled("Weekly"))
            #expect(await next(&onceEvents) == .scheduled(onceTicket.delivery))
            #expect(await next(&weeklyEvents) == .scheduled(weeklyTicket.delivery))
            #expect(onceTicket.delivery.rung == .notification && weeklyTicket.delivery.rung == .notification)

            let identifier = "ztron.\(once).1.0"
            #expect(await h.pending().contains { $0.identifier == identifier })
            h.notificationCenter.removePendingNotificationRequests(withIdentifiers: [identifier])
            #expect(await settle { await !h.pending().contains { $0.identifier == identifier } })
            center.reconcile()
            #expect(await settle { await h.pending().contains { $0.identifier == identifier } }, "reconcile() re-adds it")

            center.stop(once)
            #expect(await next(&onceEvents) == .completed, "a one-shot stopped before its fire completes, nothing rang")
            #expect(await onceEvents.next() == nil)
            center.cancelAll()
            #expect(await next(&weeklyEvents) == .cancelled)
            #expect(await settle { await center.tickets.isEmpty })
            #expect(await settle { await h.pending().isEmpty })
        }
    }

    @Test func authorizationReadsAndAGrantedCenterIsNotPromptedAgain() async throws {
        try await withSystemHarness { h in
            let read = await h.center.authorization
            #expect(read.notifications == .authorized)
            #expect(read == (await h.engine.authorization(critical: false)))
            let critical = await h.center.withCriticalAlerts().authorization
            #expect(critical == (await h.engine.authorization()), "§6.3: the critical mode passes the system value through")
            let again = await h.services.notifications.requestAuthorization(critical: false)
            #expect(again.notifications == .authorized && again.timeSensitive == read.timeSensitive)
            #expect(again.alarms == .unavailable && again.liveActivities == .unavailable && again.focusStatus == .unavailable)
        }
    }
}

/// §9.1: the environment carries the center a view hierarchy schedules through; `.alarmCenter(_:)` writes it. Nothing
/// here activates an engine, so it runs unhosted too.
@Suite struct AlarmCenterEnvironmentTests {
    @MainActor @Test func theModifierAndTheKeyCarryTheCenter() throws {
        let (center, root) = CenterPlumbingTests.center(manifest: CenterPlumbingTests.manifest)
        defer { try? FileManager.default.removeItem(at: root) }
        var values = EnvironmentValues()
        values.alarmCenter = center.keepingAliveInBackground()
        #expect(values.alarmCenter.keepAlive && values.alarmCenter.engine === center.engine)
        values.alarmCenter = center
        #expect(values.alarmCenter.keepAlive == false)
        let seen = Locked<AlarmCenter?>(nil)
        let view = CenterReader(seen: seen).alarmCenter(center.withCriticalAlerts())
        if #available(iOS 16.0, *) {
            #expect(ImageRenderer(content: view).cgImage != nil)
            let read = try #require(seen.read { $0 })
            #expect(read.criticalAlerts && read.engine === center.engine, "the view below the modifier reads its center")
        }
    }
}

/// Records the center its environment holds when SwiftUI evaluates it.
private struct CenterReader: View {
    @Environment(\.alarmCenter) private var center
    let seen: Locked<AlarmCenter?>

    var body: some View {
        seen.modify { $0 = center }
        return Text("scheduled through the environment")
    }
}
#endif
