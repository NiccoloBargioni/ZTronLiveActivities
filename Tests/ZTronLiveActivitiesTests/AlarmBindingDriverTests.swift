#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-UI-1 (R-11): the pure transitions of `.alarm(_:isActive:)` (SPEC §9.2, Appendix C-24).
@Suite struct AlarmBindingDriverTests {
    static let alarm = Alarm.countdown("drv", .minutes(5))
    static let changed = alarm.titled("Changed")
    static let delivery = Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false,
                                   breaksThroughFocus: false, customSoundInBackground: false, timeoutEnforced: true,
                                   precision: .seconds(1), burstCount: 0, materializedOccurrences: 0)

    @Test func appearTakesTheRegistryAndIgnoresItsOwnEcho() {
        var driver = AlarmBindingDriver()
        #expect(driver.appeared == false && driver.applied == nil)
        #expect(driver.appear(scheduled: false, alarm: Self.alarm) == false)
        #expect(driver.appeared && driver.applied == false && driver.alarm == Self.alarm)
        #expect(driver.transition(wanted: false, alarm: Self.alarm, scheduled: false) == .none)
        var scheduled = AlarmBindingDriver()
        #expect(scheduled.appear(scheduled: true, alarm: Self.alarm) == true)
        #expect(scheduled.transition(wanted: true, alarm: Self.alarm, scheduled: true) == .none)
    }

    @Test func trueSchedulesFalseCancelsAChangedAlarmReschedules() {
        var driver = AlarmBindingDriver()
        _ = driver.appear(scheduled: false, alarm: Self.alarm)
        #expect(driver.transition(wanted: true, alarm: Self.alarm, scheduled: false) == .schedule)
        #expect(driver.applied == nil)
        #expect(driver.observe(.scheduled(Self.delivery)) == true && driver.applied == true)
        #expect(driver.transition(wanted: true, alarm: Self.alarm, scheduled: true) == .none)
        #expect(driver.transition(wanted: true, alarm: Self.changed, scheduled: true) == .reschedule)
        #expect(driver.replacing && driver.alarm == Self.changed)
        // The replacement's own `.cancelled` is not a cancellation; its `.scheduled` confirms.
        #expect(driver.observe(.cancelled) == nil && driver.replacing == false)
        #expect(driver.observe(.scheduled(Self.delivery)) == true)
        #expect(driver.transition(wanted: false, alarm: Self.changed, scheduled: true) == .cancel)
        #expect(driver.observe(.cancelled) == false && driver.applied == false)
        #expect(driver.transition(wanted: false, alarm: Self.changed, scheduled: false) == .none)
    }

    @Test func wantedButAlreadyScheduledAndNothingToCancelAreNoOps() {
        var driver = AlarmBindingDriver()
        _ = driver.appear(scheduled: false, alarm: Self.alarm)
        // Scheduled by someone else since appear: the same alarm, nothing to do; the binding follows `.scheduled`.
        #expect(driver.transition(wanted: true, alarm: Self.alarm, scheduled: true) == .none)
        #expect(driver.transition(wanted: false, alarm: Self.changed, scheduled: false) == .none && driver.alarm == Self.changed)
        #expect(driver.observe(.scheduled(Self.delivery)) == true)
    }

    @Test func eventsDriveTheBinding() {
        var driver = AlarmBindingDriver()
        _ = driver.appear(scheduled: true, alarm: Self.alarm)
        #expect(driver.observe(.completed) == false && driver.applied == false)
        #expect(driver.observe(.fired(occurrence: 1, at: Date())) == nil)
        #expect(driver.observe(.ringing(occurrence: 1)) == nil)
        #expect(driver.observe(.stopped(.host)) == nil)
        #expect(driver.observe(.degraded(from: .notification, to: .inProcessOnly, reason: "")) == nil)
        #expect(driver.observe(.liveActivity(.ended)) == nil)
        #expect(driver.observe(.failed(.notActivated)) == nil)
        #expect(driver.observe(.cancelled) == false)
        _ = driver.transition(wanted: true, alarm: Self.alarm, scheduled: false)
        #expect(driver.failed() == false && driver.applied == false && driver.replacing == false)
    }

    @Test func disappearingNeverCancels() {
        var driver = AlarmBindingDriver()
        _ = driver.appear(scheduled: true, alarm: Self.alarm)
        #expect(driver.disappear() == .none && driver.appeared == false)
        #expect(driver.appear(scheduled: true, alarm: Self.alarm) == true)
    }
}

/// T-UI-1 and T-UI-2 (R-07, R-11) through the real center: the driver's actions performed against the engine.
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct AlarmBindingRoundTripTests {
    @Test func scheduleRescheduleCancelThroughTheCenter() async throws {
        try await withSystemHarness { h in
            let center = h.center
            let id: AlarmID = "drv"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let alarm = Alarm.countdown(id, .minutes(5)).titled("Driver")
            var driver = AlarmBindingDriver()
            #expect(driver.appear(scheduled: await center.ticket(id) != nil, alarm: alarm) == false)

            #expect(driver.transition(wanted: true, alarm: alarm, scheduled: await center.ticket(id) != nil) == .schedule)
            let ticket = try await center.schedule(alarm)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            #expect(driver.observe(.scheduled(ticket.delivery)) == true)
            #expect(await center.ticket(id)?.alarm == alarm)

            // A changed value while active replaces: exactly `.cancelled`, `.scheduled` (§4.1), the stream stays open.
            let changed = alarm.titled("Driver 2")
            #expect(driver.transition(wanted: true, alarm: changed, scheduled: await center.ticket(id) != nil) == .reschedule)
            let replaced = try await center.schedule(changed)
            #expect(await next(&events) == .cancelled)
            #expect(driver.observe(.cancelled) == nil)
            #expect(await next(&events) == .scheduled(replaced.delivery))
            #expect(driver.observe(.scheduled(replaced.delivery)) == true)
            #expect(await center.ticket(id)?.alarm == changed)

            #expect(driver.transition(wanted: false, alarm: changed, scheduled: true) == .cancel)
            center.cancel(id)
            #expect(await next(&events) == .cancelled)
            #expect(driver.observe(.cancelled) == false)
            #expect(await events.next() == nil)
            #expect(await settle { await center.ticket(id) == nil })

            // A failing schedule: the engine emits `.failed`, the driver puts the binding back to false.
            let past: AlarmID = "drv-past"
            var failing = await h.engine.events(of: past).makeAsyncIterator()
            let pastAlarm = Alarm.at(past, Date().addingTimeInterval(-60))
            var failed = AlarmBindingDriver()
            _ = failed.appear(scheduled: false, alarm: pastAlarm)
            #expect(failed.transition(wanted: true, alarm: pastAlarm, scheduled: false) == .schedule)
            await #expect(throws: AlarmError.self) { try await center.schedule(pastAlarm) }
            #expect(failed.failed() == false)
            guard case .failed(.pastDate)? = await next(&failing) else {
                Issue.record("expected .failed(.pastDate)")
                return
            }
        }
    }

    @Test func disappearingLeavesTheAlarmScheduled() async throws {
        try await withSystemHarness { h in
            let center = h.center
            let id: AlarmID = "drv-stay"
            var driver = AlarmBindingDriver()
            _ = driver.appear(scheduled: false, alarm: .countdown(id, .minutes(5)))
            #expect(driver.transition(wanted: true, alarm: .countdown(id, .minutes(5)), scheduled: false) == .schedule)
            let ticket = try await center.schedule(.countdown(id, .minutes(5)))
            #expect(await h.pending().map(\.identifier) == ["ztron.drv-stay.1.0"])
            #expect(driver.disappear() == .none)
            _ = await settle(seconds: 0.5) { false }
            #expect(await center.ticket(id) == ticket)
            #expect(await h.pending().map(\.identifier) == ["ztron.drv-stay.1.0"])
            #expect(driver.appear(scheduled: await center.ticket(id) != nil, alarm: .countdown(id, .minutes(5))) == true)
        }
    }
}
#endif
