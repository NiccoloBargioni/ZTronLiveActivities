#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

#if ZTRON_PRIVATE_ALARMS
/// T-PRV-2 (SPEC §7.6, §13.2 P8): the once-per-process eligibility of rung B against the scripted runtime, and the
/// real runtime's version gate on this simulator (no framework is ever loaded here).
@Suite struct PrivateClockEligibilityTests {
    static func state(_ fake: FakePrivateClockRuntime) -> PrivateClockState<FakePrivateClockRuntime> {
        PrivateClockState(runtime: fake, storageURL: temporaryDirectory())
    }

    static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ztron-prv-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func aboveTheCutoffIsIneligibleWithoutLoading() async {
        let fake = FakePrivateClockRuntime(.init(version: .init(majorVersion: 18, minorVersion: 2, patchVersion: 0)))
        let state = Self.state(fake)
        let rung = PrivateClockRung(state: state)
        #expect(await rung.rung == nil)
        #expect(fake.loadCalls == 0 && fake.addCalls == 0)
        #expect(await state.evaluate() == .ineligible("iOS 18.2 is above the 16.4 cutoff (§7.6, frozen); the loader was not called"))
        #expect(await state.report.contains("version: 18.2.0 (cutoff 16.4)"))
        #expect(await rung.authorization() == .unavailable)
        #expect(await rung.requestAuthorization() == .unavailable)
        #expect(PrivateClockRules.isWithinCutoff(.init(majorVersion: 16, minorVersion: 4, patchVersion: 99)))
        #expect(!PrivateClockRules.isWithinCutoff(.init(majorVersion: 16, minorVersion: 5, patchVersion: 0)))
        #expect(!PrivateClockRules.isWithinCutoff(.init(majorVersion: 17, minorVersion: 0, patchVersion: 0)))
    }

    @Test func loaderFailureIsIneligibleWithReason() async {
        let fake = FakePrivateClockRuntime(.init(loads: false))
        let state = Self.state(fake)
        #expect(await PrivateClockRung(state: state).rung == nil)
        #expect(await state.evaluate() == .ineligible("the private clock framework did not load"))
        #expect(fake.loadCalls == 1 && fake.addCalls == 0)
    }

    @Test func missingClassesAreIneligible() async {
        let fake = FakePrivateClockRuntime(.init(classesResolve: false))
        let state = Self.state(fake)
        #expect(await state.evaluate() == .ineligible("the manager or the alarm class did not resolve"))
        #expect(fake.addCalls == 0)
        #expect(await state.report.contains("selector:") == false)
    }

    @Test func slowProbeIsIneligible() async {
        // 1 s per operation: add, read back, remove take 3 s of the fake's clock, over the 2 s budget.
        let fake = FakePrivateClockRuntime(.init(latencyNanoseconds: 1_000_000_000))
        let state = Self.state(fake)
        #expect(await state.evaluate() == .ineligible("the probe took 3000 ms, over the 2 s budget"))
        #expect(fake.held.isEmpty, "the probe alarm is removed even when the probe is too slow")
    }

    @Test func probeFailuresAreIneligible() async {
        let adding = Self.state(FakePrivateClockRuntime(.init(addFailure: .backend("xpc refused"))))
        #expect(await adding.evaluate() == .ineligible("the probe failed: backend(\"xpc refused\")"))
        let unread = FakePrivateClockRuntime(.init(listsAdded: false))
        let reading = Self.state(unread)
        #expect(await reading.evaluate() == .ineligible("the probe alarm was not read back from the manager"))
        #expect(unread.removed.count == 1, "the probe alarm is removed even when it could not be read back")
        let removing = Self.state(FakePrivateClockRuntime(.init(removeFailure: .backend("gone"))))
        #expect(await removing.evaluate() == .ineligible("the probe failed: backend(\"gone\")"))
    }

    @Test func passingProbeIsEligibleOnce() async {
        let fake = FakePrivateClockRuntime()
        let state = Self.state(fake)
        let rung = PrivateClockRung(state: state)
        #expect(await rung.rung == .privateClock)
        #expect(await rung.rung == .privateClock)
        #expect(await rung.authorization() == .authorized)
        #expect(await rung.requestAuthorization() == .authorized)
        #expect(fake.loadCalls == 1 && fake.addCalls == 1, "evaluated once per process")
        #expect(fake.held.isEmpty && fake.removed.count == 1, "the disabled probe alarm was removed")
        let report = await state.report
        #expect(report.contains("framework: loaded") && report.contains("classes: resolved"))
        #expect(report.contains("selector: Manager addAlarm:") && report.contains("probe: add, read back (found), remove in 3 ms"))
        #expect(report.hasSuffix("outcome: eligible"))
    }

    @Test func probeAlarmIsDisabledAndTitled() async {
        let fake = FakePrivateClockRuntime(.init(removeFailure: .backend("keep it")))
        _ = await Self.state(fake).evaluate()
        let probe = fake.held.values.first
        #expect(probe == FakePrivateClockRuntime.Held(title: "ztron-probe", hour: 0, minute: 0, weekdays: [], enabled: false))
    }

    @Test func realRuntimeIsGatedByVersionOnThisSimulator() async {
        let runtime = SystemPrivateClockRuntime()
        #expect(!PrivateClockRules.isWithinCutoff(runtime.operatingSystemVersion), "no ≤ 16.4 runtime is installed on this machine")
        let state = PrivateClockState(runtime: runtime, storageURL: Self.temporaryDirectory())
        guard case .ineligible(let reason) = await state.evaluate() else { Issue.record("eligible above the cutoff"); return }
        #expect(reason.hasSuffix("the loader was not called"))
        #expect(await SystemClockBackend(storageURL: Self.temporaryDirectory()).rung == (TestHostEnvironment.isIOS26 ? .alarmKit : nil))
        #expect(SystemPrivateClockRuntime.repeatMask([.monday]) == 1 && SystemPrivateClockRuntime.repeatMask([.sunday]) == 64)
        #expect(SystemPrivateClockRuntime.repeatMask([.tuesday, .saturday]) == 0b10_0010)
    }
}

/// T-PRV-3: the `ClockBackend` conformance of rung B against the eligible fake: the §7.6 mapping with minute rounding,
/// the id map, `cancel`/`stop`, `scheduledIDs()` and a finished `updates`.
@Suite struct PrivateClockConformanceTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// 2027-01-04 08:55:00Z (a Monday).
    static let scheduledAt = Date(timeIntervalSince1970: 1_798_880_100)

    static func scheduled(_ alarm: ZTronLiveActivitiesCore.Alarm, at scheduledAt: Date = scheduledAt) -> ScheduledAlarm {
        let occurrences = Materializer.initialOccurrences(for: alarm.schedule, scheduledAt: scheduledAt, calendar: utc)
        return ScheduledAlarm(alarm: alarm, asset: .system, scheduledAt: scheduledAt,
                              delivery: Ladder.delivery(rung: .privateClock, authorization: .unavailable, asset: .system, burstCount: 0, materialized: 1),
                              occurrences: occurrences, liveActivityID: nil, alarmKitID: nil, keepAlive: false, criticalAlerts: false)
    }

    static func eligible() -> (FakePrivateClockRuntime, PrivateClockState<FakePrivateClockRuntime>, PrivateClockRung<FakePrivateClockRuntime>) {
        let fake = FakePrivateClockRuntime()
        let state = PrivateClockState(runtime: fake, storageURL: PrivateClockEligibilityTests.temporaryDirectory())
        return (fake, state, PrivateClockRung(state: state))
    }

    @Test func roundsToTheNearestMinute() {
        let base = Date(timeIntervalSince1970: 1_798_880_400) // 09:00:00Z
        #expect(PrivateClockRules.roundedToMinute(base.addingTimeInterval(29)) == base)
        #expect(PrivateClockRules.roundedToMinute(base.addingTimeInterval(31)) == base.addingTimeInterval(60))
        #expect(PrivateClockRules.roundedToMinute(base.addingTimeInterval(30)) == base.addingTimeInterval(60))
        #expect(PrivateClockRules.roundedToMinute(base.addingTimeInterval(-29.9)) == base)
        #expect(PrivateClockRules.roundedToMinute(base) == base)
    }

    @Test func countdownsAndFixedDatesMapToTheRoundedMinute() throws {
        let early = try PrivateClockRules.placement(for: Self.scheduled(.countdown("a", .seconds(5 * 60 + 29))), calendar: Self.utc)
        #expect(early == PrivateClockPlacement(hour: 9, minute: 0, weekdays: []))
        let late = try PrivateClockRules.placement(for: Self.scheduled(.countdown("b", .seconds(5 * 60 + 31))), calendar: Self.utc)
        #expect(late == PrivateClockPlacement(hour: 9, minute: 1, weekdays: []))
        let fixed = try PrivateClockRules.placement(for: Self.scheduled(.at("c", Self.scheduledAt.addingTimeInterval(3 * 3600 + 20))), calendar: Self.utc)
        #expect(fixed == PrivateClockPlacement(hour: 11, minute: 55, weekdays: []))
        // Ten seconds from 08:55:00 rounds to 08:55:00, which is not after the scheduling instant: the next minute.
        let soon = try PrivateClockRules.placement(for: Self.scheduled(.countdown("d", .seconds(10))), calendar: Self.utc)
        #expect(soon == PrivateClockPlacement(hour: 8, minute: 56, weekdays: []))
        // A Clock alarm names a time of day: more than 24 h ahead is refused, so the ladder degrades (D-5).
        #expect(throws: AlarmError.self) {
            try PrivateClockRules.placement(for: Self.scheduled(.at("e", Self.scheduledAt.addingTimeInterval(30 * 3600))), calendar: Self.utc)
        }
        #expect(throws: AlarmError.self) {
            try PrivateClockRules.placement(for: Self.scheduled(.every("f", .minutes(2))), calendar: Self.utc)
        }
    }

    @Test func clockAlarmsMapHourMinuteAndWeekdays() throws {
        let weekly = try PrivateClockRules.placement(for: Self.scheduled(.at("w", hour: 7, minute: 30).weekly(.monday, .friday)), calendar: Self.utc)
        #expect(weekly == PrivateClockPlacement(hour: 7, minute: 30, weekdays: [.monday, .friday]))
        let once = try PrivateClockRules.placement(for: Self.scheduled(.at("o", hour: 23, minute: 59)), calendar: Self.utc)
        #expect(once == PrivateClockPlacement(hour: 23, minute: 59, weekdays: []))
    }

    @Test func scheduleAddsAnEnabledAlarmAndRecordsItsID() async throws {
        let (fake, state, rung) = Self.eligible()
        let alarm = Self.scheduled(.at("w", hour: 7, minute: 30).titled("Wake").weekly(.monday, .friday).ringsUntilStopped())
        try await state.schedule(alarm, calendar: Self.utc)
        let held = fake.held
        #expect(held.count == 1)
        #expect(held.values.first == FakePrivateClockRuntime.Held(title: "Wake", hour: 7, minute: 30, weekdays: [.monday, .friday], enabled: true))
        #expect(await state.lastPlacement == PrivateClockPlacement(hour: 7, minute: 30, weekdays: [.monday, .friday]))
        let uuid = try #require(held.keys.first)
        #expect(await state.ids.id(for: uuid) == "w")
        #expect(state.ids.uuidOnDisk(for: "w") == uuid)
        #expect(state.ids.uuidOnDisk(for: "other") == nil)
        #expect(await rung.scheduledIDs() == ["w"])
        // A foreign alarm the manager lists is not ours.
        fake.modify { $0.foreign = [PrivateClockAlarm(id: UUID(), title: "theirs")] }
        #expect(await rung.scheduledIDs() == ["w"])
        // `sound:` is not read: the rung's sound is the system tone.
        try await rung.schedule(Self.scheduled(.countdown("c", .minutes(5)).ringsUntilStopped()), sound: .system)
        #expect(fake.held.count == 2)
        #expect(await rung.scheduledIDs() == ["w", "c"])
    }

    @Test func scheduleRefusesWhatTheMappingRefusesAndWhatTheRuntimeRefuses() async {
        let (fake, state, rung) = Self.eligible()
        await #expect(throws: AlarmError.self) {
            try await rung.schedule(Self.scheduled(.every("p", .minutes(2)).ringsUntilStopped()), sound: .system)
        }
        fake.modify { $0.addFailure = .backend("refused") }
        await #expect(throws: AlarmError.backend("refused")) {
            try await state.schedule(Self.scheduled(.countdown("c", .minutes(5))), calendar: Self.utc)
        }
        #expect(await state.ids.entries().isEmpty)
        // Not eligible: nothing is added.
        let ineligible = PrivateClockRung(state: PrivateClockState(runtime: FakePrivateClockRuntime(.init(loads: false)),
                                                                   storageURL: PrivateClockEligibilityTests.temporaryDirectory()))
        await #expect(throws: AlarmError.self) {
            try await ineligible.schedule(Self.scheduled(.countdown("c", .minutes(5))), sound: .system)
        }
        #expect(await ineligible.scheduledIDs() == nil)
    }

    @Test func cancelRemovesAndForgetsStopDismissesAndKeeps() async throws {
        let (fake, state, rung) = Self.eligible()
        try await state.schedule(Self.scheduled(.at("w", hour: 7, minute: 30).weekly(.monday)), calendar: Self.utc)
        let uuid = try #require(fake.held.keys.first)
        try rung.stop("w")
        #expect(fake.dismissed == [uuid])
        #expect(await state.ids.id(for: uuid) == "w", "a weekly alarm keeps its recurrence and its entry")
        try rung.cancel("w")
        #expect(fake.removed.count == 2 && fake.removed.last == uuid, "the probe's removal, then the alarm's")
        #expect(fake.held.isEmpty)
        #expect(await rung.scheduledIDs() == [])
        var attempts = 0
        while await state.ids.id(for: uuid) != nil, attempts < 1000 {
            attempts += 1
            await Task.yield()
        }
        #expect(await state.ids.id(for: uuid) == nil, "the map forgets the cancelled alarm")
        // Unknown ids and already missing alarms are no failure; another failure is `.backend`.
        try rung.cancel("unknown")
        try rung.stop("unknown")
        #expect(fake.removed.count == 2 && fake.dismissed.count == 1)
        try await state.schedule(Self.scheduled(.at("x", hour: 6, minute: 0)), calendar: Self.utc)
        fake.modify { $0.removeFailure = .backend("alarm not found"); $0.dismissFailure = .backend("no alarm with that id") }
        try rung.cancel("x")
        try rung.stop("x")
        fake.modify { $0.removeFailure = .backend("xpc interrupted"); $0.dismissFailure = .backend("xpc interrupted") }
        try await state.schedule(Self.scheduled(.at("y", hour: 6, minute: 0)), calendar: Self.utc)
        #expect(throws: AlarmError.backend("xpc interrupted")) { try rung.cancel("y") }
        #expect(throws: AlarmError.backend("xpc interrupted")) { try rung.stop("y") }
    }

    @Test func updatesFinishAtOnce() async {
        let (_, _, rung) = Self.eligible()
        var received = 0
        for await _ in rung.updates { received += 1 }
        #expect(received == 0)
    }
}

/// Named in both builds (T-PRV-2): in the flagged build the rung is compiled in, so the absence check does not apply.
@Suite struct PrivateRungAbsenceTests {
    @Test(.disabled("flagged build: the private rung is compiled in")) func defaultBuildHasNoPrivateRung() {}
}
#else
/// T-PRV-2, default builds: the rung is not compiled (T-PRV-1 proves the binaries carry no private API text) and the
/// clock backend dispatch is AlarmKit on 26+ and nothing below.
@Suite struct PrivateRungAbsenceTests {
    @Test func defaultBuildHasNoPrivateRung() async {
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-prv-\(UUID().uuidString)", isDirectory: true)
        let backend = SystemClockBackend(storageURL: storage)
        #expect(await backend.rung == (TestHostEnvironment.isIOS26 ? .alarmKit : nil))
        if !TestHostEnvironment.isIOS26 {
            #expect(await backend.authorization() == .unavailable)
            #expect(await backend.scheduledIDs() == nil)
            await #expect(throws: AlarmError.self) {
                try await backend.schedule(ScheduledAlarm(alarm: .countdown("c", .minutes(5)), asset: .system, scheduledAt: Date(),
                                                          delivery: Ladder.delivery(rung: .inProcessOnly, authorization: .unavailable, asset: .system,
                                                                                    burstCount: 0, materialized: 0),
                                                          occurrences: [], liveActivityID: nil, alarmKitID: nil, keepAlive: false,
                                                          criticalAlerts: false), sound: .system)
            }
        }
    }
}
#endif
#endif
