#if os(iOS)
import ActivityKit
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// T-ACT-1 (R-05) over the real `ActivityKitPresenter` inside the test host, and the 16.x deep link (§8.5): a
/// `.liveActivity()` countdown is requested when the simulator has Live Activities enabled (deferred with the reason
/// otherwise), appears in `Activity<TimerActivityAttributes>.activities`, ends on `stop`; an alarm more than 8 h away
/// is deferred; `AlarmCenter.handle(_:)` stops as the user for our link and refuses every other URL.
@Suite(.serialized, .enabled(if: TestHostEnvironment.isHosted, "needs the test host"))
struct SystemActivityTests {
    @available(iOS 16.2, *)
    @Test func liveActivityFollowsTheAlarm() async throws {
        try await withSystemHarness { h in
            let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
            print("T-ACT-1: ActivityAuthorizationInfo().areActivitiesEnabled = \(enabled); presenter enabled() = \(await h.services.activities.enabled())")
            #expect(await h.services.activities.enabled() == (enabled ? .authorized : .denied))
            let id: AlarmID = "act1"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .minutes(5)).liveActivity().titled("Tea").subtitled("green").artwork("cover"))
            let fire = try #require(ticket.nextFireDate)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            let status = await next(&events)
            if enabled {
                guard case .liveActivity(.requested(let activityID))? = status else {
                    Issue.record("expected a requested activity, got \(String(describing: status))")
                    return
                }
                #expect(ticket.liveActivityID == activityID)
                let activity = try #require(Activity<TimerActivityAttributes>.activities.first { $0.id == activityID })
                #expect(activity.attributes.alarmID == id && activity.attributes.title == "Tea" && activity.attributes.subtitle == "green")
                #expect(activity.attributes.artworkName == "cover" && activity.attributes.ringing == .once)
                #expect(activity.attributes.schemeStopURL == URL(string: "ztrontesthost://ztron-alarm/stop/act1"))
                #expect(activity.content.state.phase == .counting(start: ticket.scheduledAt, fire: fire))
                #expect(activity.content.staleDate == fire && activity.content.relevanceScore == 1)
                #expect(await h.services.activities.activeIDs().contains(activityID))

                // An update reaches the activity; unknown ids are ignored.
                await h.services.activities.update(activityID, phase: .ringing(since: fire), staleDate: nil)
                #expect(await settle { Activity<TimerActivityAttributes>.activities.first { $0.id == activityID }?.content.state.phase == .ringing(since: fire) })
                await h.services.activities.update("not-an-activity", phase: .ringing(since: fire), staleDate: nil)
                await h.services.activities.end("not-an-activity", phase: nil, dismissAfter: nil)
                await h.services.activities.end("not-an-activity", phase: .finished(at: fire), dismissAfter: fire)

                // A stop before the fire ends the activity at once (§8.6) and completes the one-shot; nothing rang, so
                // no `.stopped` (I-6: `.completed` is the one terminal event).
                await h.engine.stop(id)
                #expect(await collect(&events, until: .completed) == [.liveActivity(.ended)])
                #expect(await settle { await h.services.activities.activeIDs().isEmpty })
                #expect(await settle { !Activity<TimerActivityAttributes>.activities.contains { $0.id == activityID } })

                // R-05 phases: the in-process fire updates the activity to `.ringing`; the stop of a ringing alarm emits
                // `.stopped(.host)` and ends the activity.
                let ring: AlarmID = "act-ring"
                var ringEvents = await h.engine.events(of: ring).makeAsyncIterator()
                let ringTicket = try await h.schedule(.countdown(ring, .seconds(1)).ringsUntilStopped(timeout: .minutes(1)).liveActivity().titled("Ring"))
                let ringFire = try #require(ringTicket.nextFireDate)
                #expect(await next(&ringEvents) == .scheduled(ringTicket.delivery))
                guard case .liveActivity(.requested(let ringActivity))? = await next(&ringEvents) else {
                    Issue.record("expected a requested activity for the ringing alarm")
                    return
                }
                var trace = await collect(&ringEvents, until: .ringing(occurrence: 1))
                #expect(trace == [.fired(occurrence: 1, at: ringFire), .liveActivity(.updated)])
                #expect(await settle { Activity<TimerActivityAttributes>.activities.first { $0.id == ringActivity }?.content.state.phase == .ringing(since: ringFire) })
                #expect(await h.services.ringer.isRinging)
                await h.engine.stop(ring)
                trace += await collect(&ringEvents, until: .completed)
                #expect(trace.suffix(2) == [.stopped(.host), .liveActivity(.ended)])
                #expect(await settle { await h.services.activities.activeIDs().isEmpty })
            } else {
                #expect(status == .liveActivity(.deferred(reason: "live activities are not authorized")))
                #expect(ticket.liveActivityID == nil)
                #expect(await h.services.activities.activeIDs().isEmpty)
                await h.engine.stop(id)
                _ = await collect(&events, until: .completed)
            }

            // §8.6: an activity ended without user action stays listed as `.ended` with its final phase until
            // `dismissAfter` (an `.immediate` end removes it from `activities`, as the stops above show).
            if enabled {
                let presenter = h.services.activities
                let now = Date()
                let scheduled = ScheduledAlarm(alarm: .countdown("act-final", .minutes(1)).titled("Final"), asset: .system,
                                               scheduledAt: now, delivery: ticket.delivery, occurrences: [],
                                               liveActivityID: nil, alarmKitID: nil, keepAlive: false, criticalAlerts: false)
                let finalID = try await presenter.request(scheduled, phase: .counting(start: now, fire: now.addingTimeInterval(60)),
                                                          staleDate: now.addingTimeInterval(60))
                await presenter.end(finalID, phase: .finished(at: now), dismissAfter: now.addingTimeInterval(15 * 60))
                #expect(await settle {
                    guard let ended = Activity<TimerActivityAttributes>.activities.first(where: { $0.id == finalID }) else { return false }
                    return ended.activityState == .ended && ended.content.state.phase == .finished(at: now)
                })
                await presenter.end(finalID, phase: nil, dismissAfter: nil)
            }

            // D-9: a fire more than 8 h away is deferred until a reconciliation inside the window.
            let far: AlarmID = "act-far"
            var farEvents = await h.engine.events(of: far).makeAsyncIterator()
            let farTicket = try await h.schedule(.countdown(far, .hours(9)).liveActivity().titled("Far"))
            #expect(await next(&farEvents) == .scheduled(farTicket.delivery))
            let reason = enabled ? "the next fire is more than 8 hours away" : "live activities are not authorized"
            #expect(await next(&farEvents) == .liveActivity(.deferred(reason: reason)))
            #expect(farTicket.liveActivityID == nil)
        }
    }

    @Test func deepLinkStopsAsTheUserAndRefusesForeignURLs() async throws {
        try await withSystemHarness { h in
            let id = AlarmID("deep link/α β")
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .seconds(1)).ringsUntilStopped(timeout: .minutes(1)).titled("Deep"))
            #expect(await next(&events) == .scheduled(ticket.delivery))
            let center = h.center
            for foreign in ["https://example.com/ztron-alarm/stop/x", "ztrontesthost://other/stop/x", "ztrontesthost://ztron-alarm/cancel/x",
                            "ztrontesthost://ztron-alarm/stop/", "demo://ztron-alarm/stop/x"] {
                #expect(center.handle(try #require(URL(string: foreign))) == false, "\(foreign)")
            }
            // Ours, but no such alarm: handled (true) and a no-op.
            #expect(center.handle(try #require(URL(string: "ZTronTestHost://ztron-alarm/stop/unknown-id"))) == true)
            _ = await collect(&events, until: .ringing(occurrence: 1))
            #expect(await h.services.ringer.isRinging)
            let url = try #require(StopLink.url(scheme: "ztrontesthost", id: id))
            #expect(url.absoluteString.contains("%2F") && url.absoluteString.contains("%20"))
            #expect(center.handle(url))
            #expect(await collect(&events, until: .completed) == [.stopped(.user)])
            #expect(await settle { await h.services.ringer.isRinging == false })
            #expect(await settle { await h.pending().isEmpty })
            #expect(await h.engine.ticket(id) == nil)
        }
    }
}
#endif
