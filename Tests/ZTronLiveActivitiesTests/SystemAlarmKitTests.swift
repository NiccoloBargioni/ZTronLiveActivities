#if os(iOS)
import AlarmKit
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-AK-1 … T-AK-3 (SPEC §13.2 P6; R-03, R-08) over the real `AlarmManager.shared`, inside the test host on the 26.4
/// leg: the host declares `NSAlarmKitUsageDescription` and the grant UI test accepted the AlarmKit alert. Reported
/// skipped on 18.2 and in the package scheme. The suite owns the simulator's alarms: every test starts from none.
@Suite(.serialized, .enabled(if: TestHostEnvironment.isHosted && TestHostEnvironment.isIOS26, "needs the test host on iOS 26"))
struct SystemAlarmKitTests {
    /// T-AK-1: an alarm-grade one-shot takes rung A with its guarantees and one system alarm, no notification request;
    /// `cancel` removes it; chime-grade and periodic alarms stay on rung D (D-2, D-6).
    @available(iOS 26.0, *)
    @Test func alarmGradeOneShotTakesRungA() async throws {
        AlarmKitSystem.removeAll()
        try await withSystemHarness(alarmKit: true) { h in
            let authorization = await h.engine.authorization()
            #expect(authorization.alarms == .authorized && authorization.bestRung == .alarmKit, "\(authorization)")
            let id: AlarmID = "ak"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .minutes(5)).ringsUntilStopped().titled("AK").subtitled("rung A"))
            let delivery = ticket.delivery
            #expect(delivery.rung == .alarmKit && delivery.survivesTermination && delivery.breaksThroughSilentMode && delivery.breaksThroughFocus)
            #expect(delivery.timeoutEnforced == false && delivery.materializedOccurrences == 1 && delivery.burstCount == 0)
            #expect(delivery.customSoundInBackground == false && delivery.precision == .seconds(1))
            #expect(ticket.nextFireDate == ticket.scheduledAt.addingTimeInterval(300))
            #expect(await next(&events) == .scheduled(delivery))

            let alarm = try #require(AlarmKitSystem.alarm(id))
            #expect(alarm.countdownDuration == .init(preAlert: 300, postAlert: nil) && alarm.schedule == nil)
            #expect(alarm.state == .countdown, "\(alarm.state)")
            #expect(await h.pending().isEmpty)
            let entries = await h.services.clock.alarmKitIDs.entries()
            #expect(entries.map(\.uuid) == [id.alarmKitUUID] && entries.map(\.entry.id) == [id])
            #expect(FileManager.default.fileExists(atPath: h.services.clock.alarmKitIDs.url.path))
            #expect(await h.services.clock.scheduledIDs() == [id])

            await h.engine.cancel(id)
            #expect(await next(&events) == .cancelled)
            #expect(await events.next() == nil)
            #expect(await settle { AlarmKitSystem.alarm(id) == nil })
            #expect(await h.engine.tickets.isEmpty)
            #expect(await settle { await h.services.clock.alarmKitIDs.entries().isEmpty })

            let chime = try await h.schedule(.countdown("ak-chime", .minutes(5)).titled("Chime"))
            #expect(chime.delivery.rung == .notification && AlarmKitSystem.alarm("ak-chime") == nil)
            let periodic = try await h.schedule(.every("ak-periodic", .minutes(2)).ringsUntilStopped().titled("Periodic"))
            #expect(periodic.delivery.rung == .notification && AlarmKitSystem.alarm("ak-periodic") == nil)
            #expect(await h.pending().count >= 2)
        }
    }

    /// T-AK-2 (R-03): weekly and one-shot clock alarms become `.relative` schedules, a date becomes `.fixed`; the A2
    /// bundled sound and the forced A1 names are accepted by `schedule` (whether A1 plays is Appendix E-2).
    @available(iOS 26.0, *)
    @Test func clockSchedulesMapAndSoundsAreAccepted() async throws {
        AlarmKitSystem.removeAll()
        try await withSystemHarness(alarmKit: true) { h in
            let weekly: AlarmID = "ak-weekly"
            var weeklyEvents = await h.engine.events(of: weekly).makeAsyncIterator()
            let ticket = try await h.schedule(.at(weekly, hour: 7, minute: 30).weekly(.thursday, .monday).ringsUntilStopped().titled("Weekly"))
            let before = await collect(&weeklyEvents, until: .scheduled(ticket.delivery))
            #expect(ticket.delivery.rung == .alarmKit && ticket.delivery.materializedOccurrences == 2, "events before .scheduled: \(before)")
            if let alarm = AlarmKitSystem.alarm(weekly) {
                #expect(alarm.schedule == .relative(.init(time: .init(hour: 7, minute: 30), repeats: .weekly([.monday, .thursday]))))
                #expect(alarm.countdownDuration == nil && alarm.state == .scheduled, "\(alarm.state)")
            } else {
                Issue.record("the weekly alarm is not in the system")
            }

            let once: AlarmID = "ak-clock-once"
            var onceEvents = await h.engine.events(of: once).makeAsyncIterator()
            let onceTicket = try await h.schedule(.at(once, hour: 23, minute: 59).ringsUntilStopped().titled("Once"))
            let onceBefore = await collect(&onceEvents, until: .scheduled(onceTicket.delivery))
            #expect(onceTicket.delivery.rung == .alarmKit, "events before .scheduled: \(onceBefore)")
            #expect(AlarmKitSystem.alarm(once)?.schedule == .relative(.init(time: .init(hour: 23, minute: 59), repeats: .never)))

            let fixed: AlarmID = "ak-fixed"
            var fixedEvents = await h.engine.events(of: fixed).makeAsyncIterator()
            let date = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 3600).rounded(.down))
            let fixedTicket = try await h.schedule(.at(fixed, date).ringsUntilStopped().titled("Fixed"))
            let fixedBefore = await collect(&fixedEvents, until: .scheduled(fixedTicket.delivery))
            #expect(fixedTicket.delivery.rung == .alarmKit && fixedTicket.occurrences == [date], "events before .scheduled: \(fixedBefore)")
            if case .fixed(let stored)? = AlarmKitSystem.alarm(fixed)?.schedule {
                #expect(abs(stored.timeIntervalSince(date)) < 1)
            } else {
                Issue.record("expected .fixed, got \(String(describing: AlarmKitSystem.alarm(fixed)?.schedule))")
            }
            #expect(await h.pending().isEmpty)

            // A2: the host's bundled caf, by name.
            let bundled: AlarmID = "ak-bundled"
            let chimed = try await h.schedule(.countdown(bundled, .minutes(10)).sound(.bundled("testhost-chime.caf")).ringsUntilStopped().titled("Bundled"))
            #expect(chimed.delivery.rung == .alarmKit && chimed.delivery.customSoundInBackground)
            #expect(AlarmKitSystem.alarm(bundled) != nil)
            #expect(await h.services.clock.alarmKitIDs.lastScheduledConfiguration?.hasSuffix("sound named(\"testhost-chime.caf\")") == true)

            // A1 forced (E-2): the Library/Sounds file by name, with and without the extension.
            let track = PCMTrack.mono().appendingSine(frequency: 440, duration: .seconds(2))
            await h.services.clock.alarmKitIDs.overrideSound(.librarySounds)
            let named = try await h.schedule(.countdown("ak-a1", .minutes(10)).sound(.pcm(track)).ringsUntilStopped().titled("A1"))
            guard case .prepared(let asset) = named.alarm.sound else { Issue.record("expected .prepared, got \(named.alarm.sound)"); return }
            #expect(named.delivery.rung == .alarmKit && named.delivery.customSoundInBackground == false)
            #expect(AlarmKitSystem.alarm("ak-a1") != nil)
            #expect(await h.services.clock.alarmKitIDs.lastScheduledConfiguration?.hasSuffix("sound named(\"ztron-\(asset.digest).caf\")") == true)
            let sounds = h.root.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("Sounds", isDirectory: true)
            #expect(FileManager.default.fileExists(atPath: sounds.appendingPathComponent("ztron-\(asset.digest).caf").path))
            await h.services.clock.alarmKitIDs.overrideSound(.librarySoundsWithoutExtension)
            let bare = try await h.schedule(.countdown("ak-a1-bare", .minutes(10)).sound(.pcm(track)).ringsUntilStopped().titled("A1 bare"))
            #expect(bare.delivery.rung == .alarmKit && AlarmKitSystem.alarm("ak-a1-bare") != nil)
            #expect(await h.services.clock.alarmKitIDs.lastScheduledConfiguration?.hasSuffix("sound named(\"ztron-\(asset.digest)\")") == true)
            await h.services.clock.alarmKitIDs.overrideSound(.standard)
            #expect(AlarmKitSystem.alarms().count == 6, "\(AlarmKitSystem.alarms().map(\.id))")
        }
        #expect(await settle { AlarmKitSystem.alarms().isEmpty })
    }

    /// T-AK-3 (R-08): the registry restores a rung-A ticket matched by `alarmKitUUID` without a second system alarm;
    /// an alarm the user removed behind the engine's back is discovered through `scheduledIDs()` (§4.6 step 4) as
    /// `.completed` with the registry and the id map emptied.
    @available(iOS 26.0, *)
    @Test func rungATicketSurvivesRelaunchAndUserRemovalIsDiscovered() async throws {
        AlarmKitSystem.removeAll()
        let first = SystemHarness(alarmKit: true)
        defer { try? FileManager.default.removeItem(at: first.root) }
        await first.engine.activate()
        let id: AlarmID = "ak-relaunch"
        let alarm = ZTronLiveActivitiesCore.Alarm.countdown(id, .minutes(5)).ringsUntilStopped().titled("Relaunch").subtitled("R-08")
        let ticket = try await first.schedule(alarm)
        #expect(ticket.delivery.rung == .alarmKit)
        await first.engine.shutdown()

        let second = SystemHarness(alarmKit: true, root: first.root)
        var events = await second.engine.events(of: id).makeAsyncIterator()
        await second.engine.activate()
        let restored = try #require(await second.engine.ticket(id))
        #expect(restored.delivery == ticket.delivery && restored.alarm == alarm)
        #expect(abs((restored.nextFireDate ?? .distantPast).timeIntervalSince(ticket.nextFireDate ?? .distantFuture)) < 0.001)
        #expect(AlarmKitSystem.alarms().filter { $0.id == id.alarmKitUUID }.count == 1)
        #expect(await second.services.clock.scheduledIDs() == [id])
        #expect(await second.services.clock.alarmKitIDs.entries().map(\.entry.id) == [id])

        try AlarmManager.shared.cancel(id: id.alarmKitUUID)
        #expect(await settle { AlarmKitSystem.alarm(id) == nil })
        await second.engine.reconcile()
        #expect(await collect(&events, until: .completed) == [])
        #expect(await events.next() == nil)
        #expect(await second.engine.tickets.isEmpty)
        #expect(await settle { await second.services.clock.alarmKitIDs.entries().isEmpty })
        await second.engine.shutdown()
    }

    /// `alarmUpdates`: a short countdown reaches `.alerting` on the system side; the engine fires once (I-6) through
    /// whichever arrives first, the in-process fire loop (then rung E rings) or the `.alerting` update (no ringer,
    /// §7.2); a host `stop` cancels the system alarm and ends the ring with `.stopped(.host)` in both orders: rung E's
    /// ring, or the system's ring the `.alerting` reported, which the engine remembers until a stop ends it.
    @available(iOS 26.0, *)
    @Test func shortCountdownAlertsAndHostStopDismissesIt() async throws {
        AlarmKitSystem.removeAll()
        try await withSystemHarness(alarmKit: true) { h in
            let id: AlarmID = "ak-ring"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .seconds(3)).ringsUntilStopped(timeout: .seconds(30)).titled("Ring"))
            #expect(ticket.delivery.rung == .alarmKit)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            let fire = ticket.scheduledAt.addingTimeInterval(3)
            #expect(await next(&events) == .fired(occurrence: 1, at: fire))
            #expect(await next(&events) == .ringing(occurrence: 1))
            #expect(abs(Date().timeIntervalSince(fire)) < 3)
            #expect(await settle(seconds: 8) { AlarmKitSystem.alarm(id)?.state == .alerting }, "\(String(describing: AlarmKitSystem.alarm(id)))")
            let rangInProcess = await h.services.ringer.isRinging
            await h.engine.stop(id)
            let rest = await collect(&events, until: .completed)
            #expect(rest == [.stopped(.host)], "rang in process: \(rangInProcess), events: \(rest)")
            #expect(await events.next() == nil)
            #expect(await settle { AlarmKitSystem.alarm(id) == nil })
            #expect(await h.services.ringer.isRinging == false)
        }
    }

    /// The user's Stop (here `AlarmManager.stop`, what the system's Stop button does) removes the one-shot from the
    /// system; the `updates` diff reports `.removed` and the engine answers `.stopped(.user)`, `.completed` (§4.6
    /// step 4), silencing rung E if it was ringing.
    @available(iOS 26.0, *)
    @Test func userStopIsObservedThroughAlarmUpdates() async throws {
        AlarmKitSystem.removeAll()
        try await withSystemHarness(alarmKit: true) { h in
            let id: AlarmID = "ak-user-stop"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            let ticket = try await h.schedule(.countdown(id, .seconds(3)).ringsUntilStopped(timeout: .seconds(30)).titled("User stop"))
            #expect(ticket.delivery.rung == .alarmKit)
            await collect(&events, until: .ringing(occurrence: 1))
            #expect(await settle(seconds: 8) { AlarmKitSystem.alarm(id)?.state == .alerting })
            try AlarmManager.shared.stop(id: id.alarmKitUUID)
            #expect(await next(&events) == .stopped(.user))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(await settle { AlarmKitSystem.alarm(id) == nil })
            #expect(await h.services.ringer.isRinging == false)
            #expect(await h.engine.tickets.isEmpty)
            #expect(await settle { await h.services.clock.alarmKitIDs.entries().isEmpty })
        }
    }
}

/// The rung tolerates the system not holding an alarm (`cancel`/`stop` of an id never scheduled, or already gone).
@Suite(.serialized, .enabled(if: TestHostEnvironment.isHosted && TestHostEnvironment.isIOS26, "needs the test host on iOS 26"))
struct SystemAlarmKitToleranceTests {
    @available(iOS 26.0, *)
    @Test func cancelAndStopOfAMissingAlarmDoNotThrow() async throws {
        AlarmKitSystem.removeAll()
        let missing = UUID()
        var raw = "none"
        do { try AlarmManager.shared.cancel(id: missing) } catch { raw = String(describing: error) }
        print("AlarmKit cancel(id:) of a missing alarm: \(raw)")
        try await withSystemHarness(alarmKit: true) { h in
            #expect(throws: Never.self) { try h.services.clock.cancel("never-scheduled") }
            #expect(throws: Never.self) { try h.services.clock.stop("never-scheduled") }
            #expect(await h.services.clock.scheduledIDs() == [])
        }
    }
}

/// The simulator's AlarmKit state, read directly.
@available(iOS 26.0, *)
enum AlarmKitSystem {
    static func alarms() -> [AlarmKit.Alarm] { (try? AlarmManager.shared.alarms) ?? [] }

    static func alarm(_ id: AlarmID) -> AlarmKit.Alarm? { alarms().first { $0.id == id.alarmKitUUID } }

    /// Every alarm of the host goes, whichever test or run left it.
    static func removeAll() {
        for alarm in alarms() { try? AlarmManager.shared.cancel(id: alarm.id) }
    }
}
#endif
