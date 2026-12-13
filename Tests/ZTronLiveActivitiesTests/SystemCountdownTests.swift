#if os(iOS)
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-SYS-1 (R-02) and T-SYS-2 (R-03) against the real `UNUserNotificationCenter` of the test host.
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SystemCountdownTests {
    @Test func countdownOnRungDFiresAndRingsOnTime() async throws {
        try await withSystemHarness { h in
            let id: AlarmID = "sys1"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let alarm = Alarm.countdown(id, .seconds(5)).ringsUntilStopped(timeout: .seconds(10)).titled("Pasta").subtitled("al dente")
            let ticket = try await h.schedule(alarm)
            let fire = ticket.scheduledAt.addingTimeInterval(5)
            #expect(ticket.delivery.rung == .notification && ticket.delivery.burstCount == 5 && ticket.nextFireDate == fire)
            #expect(await next(&events) == .scheduled(ticket.delivery))

            let pending = await h.pending()
            #expect(Set(pending.map(\.identifier)) == Set((0 ..< 5).map { "ztron.sys1.1.\($0)" }))
            let first = try #require(pending.first { $0.identifier == "ztron.sys1.1.0" })
            let trigger = try #require(first.trigger as? UNCalendarNotificationTrigger)
            #expect(!trigger.repeats)
            let triggerDate = try #require(trigger.nextTriggerDate())
            #expect(abs(triggerDate.timeIntervalSince(fire)) < 1)
            #expect(first.content.title == "Pasta" && first.content.body == "al dente")
            #expect(first.content.threadIdentifier == "ztron.sys1" && first.content.categoryIdentifier == NotificationRung.category)
            #expect(first.content.userInfo["ztron.id"] as? String == "sys1")
            #expect(first.content.userInfo["ztron.occurrence"] as? String == "1" && first.content.userInfo["ztron.burst"] as? String == "0")
            #expect(first.content.interruptionLevel == .timeSensitive && first.content.relevanceScore == 1)

            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(abs(Date().timeIntervalSince(fire)) < 2)
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(abs(Date().timeIntervalSince(fire)) < 2)
            #expect(await h.services.ringer.isRinging)
            await h.engine.stop(id)
            #expect(await next(&events) == .stopped(.host))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(await h.services.ringer.isRinging == false)
            #expect(await settle { await h.pending().isEmpty })
        }
    }

    @Test func clockAlarmsProduceCalendarTriggers() async throws {
        try await withSystemHarness { h in
            let calendar = Calendar.autoupdatingCurrent
            let weekly: AlarmID = "weekly"
            let ticket = try await h.schedule(.at(weekly, hour: 7, minute: 30).weekly(.monday, .thursday).titled("Weekly"))
            #expect(ticket.delivery.rung == .notification && ticket.occurrences.count == 2)
            for date in ticket.occurrences {
                let components = calendar.dateComponents([.hour, .minute, .weekday], from: date)
                #expect(components.hour == 7 && components.minute == 30 && [2, 5].contains(components.weekday ?? 0))
            }
            let pending = await h.pending()
            for weekday in [Weekday.monday, .thursday] {
                let request = try #require(pending.first { $0.identifier == "ztron.weekly.\(weekday.rawValue).0" })
                let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
                #expect(trigger.repeats)
                #expect(trigger.dateComponents.weekday == weekday.rawValue && trigger.dateComponents.hour == 7 && trigger.dateComponents.minute == 30)
                #expect(trigger.dateComponents.year == nil && trigger.dateComponents.day == nil)
                let nextDate = try #require(trigger.nextTriggerDate())
                #expect(calendar.component(.weekday, from: nextDate) == weekday.rawValue)
            }

            let once: AlarmID = "once"
            let date = Date().addingTimeInterval(90.4)
            let oneShot = try await h.schedule(.at(once, date))
            #expect(oneShot.occurrences == [date])
            let request = try #require(await h.pending().first { $0.identifier == "ztron.once.1.0" })
            let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
            #expect(!trigger.repeats)
            let expected = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            #expect(trigger.dateComponents.year == expected.year && trigger.dateComponents.month == expected.month && trigger.dateComponents.day == expected.day)
            #expect(trigger.dateComponents.hour == expected.hour && trigger.dateComponents.minute == expected.minute && trigger.dateComponents.second == expected.second)
            let triggerDate = try #require(trigger.nextTriggerDate())
            #expect(abs(triggerDate.timeIntervalSince(date)) < 1)
        }
    }
}
#endif
