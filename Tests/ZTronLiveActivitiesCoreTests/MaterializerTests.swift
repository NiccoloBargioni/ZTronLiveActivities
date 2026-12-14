import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The materializer's pure maths (SPEC D-6 … D-8, §7.1) and T-DET-1 extended to it (R-23).
@Suite struct MaterializerTests {
    static let t0 = Harness.t0
    static let rome = Fixtures.rome

    @Test func identifiersAndFlags() {
        #expect(Materializer.threadIdentifier(for: "pasta") == "ztron.pasta")
        #expect(Materializer.repeatingIdentifier(for: "pasta") == "ztron.pasta.0.0")
        #expect(Materializer.canRepeat(.periodic(every: .minutes(1), from: nil, until: .never)))
        #expect(Materializer.canRepeat(.periodic(every: .minutes(1), from: Self.t0, until: .never)))
        #expect(!Materializer.canRepeat(.periodic(every: .seconds(59), from: nil, until: .never)))
        #expect(!Materializer.canRepeat(.periodic(every: .minutes(1), from: nil, until: .count(3))))
        #expect(!Materializer.canRepeat(.periodic(every: .minutes(1), from: nil, until: .date(Self.t0))))
        #expect(!Materializer.canRepeat(.countdown(.minutes(1))))
        #expect(Materializer.repeatsImmediately(.periodic(every: .minutes(1), from: nil, until: .never)))
        #expect(!Materializer.repeatsImmediately(.periodic(every: .minutes(1), from: Self.t0, until: .never)))
        #expect(!Materializer.repeatsImmediately(.periodic(every: .seconds(1), from: nil, until: .never)))
        #expect(!Materializer.repeatsImmediately(.fixed(Self.t0)))
        #expect(Materializer.lookAhead(for: .periodic(every: .seconds(1), from: nil, until: .count(2))) == 24)
        #expect(Materializer.lookAhead(for: .clock(hour: 1, minute: 2, repeatsOn: [.monday, .tuesday, .sunday])) == 3)
        #expect(Materializer.lookAhead(for: .clock(hour: 1, minute: 2, repeatsOn: [])) == 1)
        #expect(Materializer.lookAhead(for: .countdown(.zero)) == 1 && Materializer.lookAhead(for: .fixed(Self.t0)) == 1)
        let periodic = Schedule.periodic(every: .seconds(90), from: nil, until: .never)
        #expect(Materializer.index(of: Self.t0.addingTimeInterval(270.4), in: periodic, scheduledAt: Self.t0, calendar: Self.rome) == 3)
        #expect(Materializer.index(of: Self.t0.addingTimeInterval(-500), in: periodic, scheduledAt: Self.t0, calendar: Self.rome) == 1)
        let anchored = Schedule.periodic(every: .seconds(0.5), from: Self.t0.addingTimeInterval(-10), until: .never)
        #expect(Materializer.index(of: Self.t0.addingTimeInterval(-7), in: anchored, scheduledAt: Self.t0, calendar: Self.rome) == 3)
        let weekly = Schedule.clock(hour: 9, minute: 0, repeatsOn: [.friday])
        #expect(Materializer.index(of: Self.t0, in: weekly, scheduledAt: Self.t0, calendar: Self.rome) == Weekday.friday.rawValue)
        #expect(Materializer.index(of: Self.t0, in: .clock(hour: 9, minute: 0, repeatsOn: []), scheduledAt: Self.t0, calendar: Self.rome) == 1)
        #expect(Materializer.index(of: Self.t0, in: .countdown(.zero), scheduledAt: Self.t0, calendar: Self.rome) == 1)
        #expect(Materializer.pastDate(of: .fixed(Self.t0), scheduledAt: Self.t0.addingTimeInterval(9)) == Self.t0)
        #expect(Materializer.pastDate(of: .periodic(every: .seconds(1), from: nil, until: .date(Self.t0)), scheduledAt: .distantPast) == Self.t0)
        #expect(Materializer.pastDate(of: .periodic(every: .seconds(1), from: nil, until: .count(1)), scheduledAt: Self.t0) == Self.t0)
        #expect(Materializer.pastDate(of: .clock(hour: 1, minute: 1, repeatsOn: []), scheduledAt: Self.t0) == Self.t0)
        #expect(Materializer.pastDate(of: .countdown(.zero), scheduledAt: Self.t0) == Self.t0)
    }

    @Test func initialOccurrences() {
        let zero = Materializer.initialOccurrences(for: .countdown(.zero), scheduledAt: Self.t0, calendar: Self.rome)
        #expect(zero == [Build.occurrence(Self.t0, 1)])
        #expect(Materializer.initialOccurrences(for: .fixed(Self.t0.addingTimeInterval(-1)), scheduledAt: Self.t0, calendar: Self.rome).isEmpty)
        let periodic = Materializer.initialOccurrences(for: .periodic(every: .minutes(1), from: nil, until: .count(3)), scheduledAt: Self.t0, calendar: Self.rome)
        #expect(periodic == (1 ... 3).map { Build.occurrence(Self.t0.addingTimeInterval(Double($0) * 60), $0) })
        let weekly = Materializer.initialOccurrences(for: .clock(hour: 7, minute: 30, repeatsOn: [.monday, .wednesday]), scheduledAt: Self.t0, calendar: Self.rome)
        #expect(weekly.map(\.index) == [2, 4] && weekly.map(\.date) == [Fixtures.date(2026, 3, 30, 7, 30, in: Self.rome), Fixtures.date(2026, 4, 1, 7, 30, in: Self.rome)])
        let many = Materializer.initialOccurrences(for: .periodic(every: .seconds(1), from: nil, until: .never), scheduledAt: Self.t0, calendar: Self.rome)
        #expect(many.count == 24 && many.last?.index == 24)
    }

    @Test func refreshKeepsDueOccurrencesInsideTheLatenessWindow() {
        let alarm = Build.scheduled(.every("p", .minutes(1)).occurrences(5))
        let marked = alarm.with(occurrences: alarm.occurrences.map { Build.occurrence($0.date, $0.index, ["ztron.p.\($0.index).0"]) })
        let soon = Materializer.refreshed(marked, after: Self.t0.addingTimeInterval(70), calendar: Self.rome)
        #expect(soon.map(\.index) == [1, 2, 3, 4, 5] && soon.map(\.requestIdentifiers) == (1 ... 5).map { ["ztron.p.\($0).0"] })
        let late = Materializer.refreshed(marked, after: Self.t0.addingTimeInterval(100), calendar: Self.rome)
        #expect(late.map(\.index) == [2, 3, 4, 5])
        let first = marked.marking(fired: marked.occurrences[0])
        let fired = Materializer.refreshed(first, after: Self.t0.addingTimeInterval(70), calendar: Self.rome)
        #expect(fired.map(\.index) == [1, 2, 3, 4, 5] && fired[0].fired && fired[0].requestIdentifiers.isEmpty)
        let second = first.marking(fired: marked.occurrences[1])
        let twice = Materializer.refreshed(second, after: Self.t0.addingTimeInterval(130), calendar: Self.rome)
        #expect(twice.map(\.index) == [2, 3, 4, 5] && twice[0].fired && !twice[1].fired)
        let grown = Materializer.refreshed(alarm.with(occurrences: Array(alarm.occurrences.prefix(2))), after: Self.t0, calendar: Self.rome)
        #expect(grown.count == 5 && grown.allSatisfy { $0.requestIdentifiers.isEmpty })
        let oneShot = Build.scheduled(.countdown("c", .minutes(1)))
        #expect(Materializer.refreshed(oneShot, after: Self.t0.addingTimeInterval(9_999), calendar: Self.rome) == oneShot.occurrences)
        let weekly = Build.scheduled(.at("w", hour: 9, minute: 30).weekly(.friday))
        let nextWeek = Materializer.refreshed(weekly, after: Self.t0.addingTimeInterval(3_600), calendar: Self.rome)
        #expect(nextWeek.map(\.date) == [Fixtures.date(2026, 4, 3, 9, 30, in: Self.rome)] && nextWeek.map(\.index) == [6])
        let friday = Build.occurrence(weekly.occurrences[0].date, 6, ["ztron.w.6.0", "ztron.w.6.1"])
        let held = weekly.with(occurrences: [friday]).marking(fired: friday)
        let rolled = Materializer.refreshed(held, after: Self.t0.addingTimeInterval(3_600), calendar: Self.rome)
        #expect(rolled.map(\.index) == [6, 6] && rolled[0].fired && rolled[0].requestIdentifiers == ["ztron.w.6.0"])
        #expect(rolled[1].requestIdentifiers == ["ztron.w.6.0", "ztron.w.6.1"])
        #expect(Materializer.isStanding("ztron.w.6.0", of: weekly) && !Materializer.isStanding("ztron.w.6.1", of: weekly))
        #expect(Materializer.isStanding("ztron.w.0.0", of: weekly) && !Materializer.isStanding("junk", of: weekly))
        #expect(Materializer.isStanding("ztron.p.0.0", of: alarm) && !Materializer.isStanding("ztron.p.1.0", of: alarm))
        #expect(!Materializer.isStanding("ztron.c.1.0", of: Build.scheduled(.countdown("c", .zero))))
    }

    @Test func requestShapes() throws {
        #expect(Materializer.request(for: Build.scheduled(.countdown("e", .minutes(1)), rung: .inProcessOnly)) == nil)
        #expect(Materializer.request(for: Build.scheduled(.countdown("a", .minutes(1)).ringsUntilStopped(), rung: .alarmKit)) == nil)
        let one = try #require(Materializer.request(for: Build.scheduled(.countdown("c", .minutes(1)).ringsUntilStopped(timeout: .seconds(20)))))
        #expect(one.shape == .oneShot(ringing: .untilStopped(timeout: .seconds(20)), notificationDuration: .seconds(2)) && one.fires.count == 1)
        let weekly = try #require(Materializer.request(for: Build.scheduled(.at("w", hour: 7, minute: 0).weekly(.monday, .sunday), rung: .criticalNotification)))
        #expect(weekly.shape == .weekly && weekly.fires.map(\.index).sorted() == [1, 2])
        let sundayAndMonday = Build.scheduled(.at("w", hour: 7, minute: 0).weekly(.monday, .sunday),
                                              rung: .criticalNotification)
        let sunday = try #require(sundayAndMonday.occurrences.first { $0.index == Weekday.sunday.rawValue })
        let rolled = try #require(Materializer.request(for: sundayAndMonday.marking(fired: sunday)))
        #expect(rolled.fires.map(\.index) == [2])
        let lookAhead = try #require(Materializer.request(for: Build.scheduled(.every("p", .seconds(30)).occurrences(4))))
        #expect(lookAhead.shape == .lookAhead && lookAhead.fires.map(\.index) == [1, 2, 3, 4])
        let repeating = try #require(Materializer.request(for: Build.scheduled(.every("r", .minutes(2))).enteringRepeatingMode()))
        #expect(repeating.shape == .oneShot(ringing: .once, notificationDuration: .seconds(2)))
        #expect(repeating.fires == [SlotBudget.Fire(index: 0, date: Self.t0.addingTimeInterval(120))])
        #expect(Materializer.isRepeating(Build.scheduled(.every("r", .minutes(2))).enteringRepeatingMode()))
        #expect(!Materializer.isRepeating(Build.scheduled(.every("r", .minutes(2)))))
    }

    @Test func assigningAndSpecs() throws {
        let alarm = Build.scheduled(.countdown("c", .minutes(1)).ringsUntilStopped(timeout: .seconds(6)).titled("T").subtitled("S"),
                                    rung: .criticalNotification, asset: Build.asset, authorization: .criticalOnly)
        let allocation = try SlotBudget.plan([try #require(Materializer.request(for: alarm))]).admit("c")
        #expect(allocation.identifiers == ["ztron.c.1.0"])
        let assigned = Materializer.assigning(allocation, to: alarm, after: Self.t0, held: [])
        #expect(assigned == [Build.occurrence(Self.t0.addingTimeInterval(60), 1, ["ztron.c.1.0"])])
        let late = Materializer.assigning(allocation, to: alarm, after: Self.t0.addingTimeInterval(61), held: [])
        #expect(late[0].requestIdentifiers.isEmpty)
        let held = Materializer.assigning(allocation, to: alarm, after: Self.t0.addingTimeInterval(61), held: ["ztron.c.1.0"])
        #expect(held[0].requestIdentifiers == ["ztron.c.1.0"])
        let firedAlarm = alarm.marking(fired: alarm.occurrences[0])
        #expect(Materializer.assigning(allocation, to: firedAlarm, after: Self.t0, held: []) == firedAlarm.occurrences)
        let specs = Materializer.specs(for: alarm, allocation: allocation, adding: ["ztron.c.1.0"], after: Self.t0)
        let userInfo: [String: String] = ["ztron.id": "c", "ztron.occurrence": "1", "ztron.burst": "0"]
        let expected = NotificationRequestSpec(identifier: "ztron.c.1.0", trigger: .at(Self.t0.addingTimeInterval(60)), title: "T", body: "S",
                                               threadIdentifier: "ztron.c", soundFileName: "ztron-0123456789abcdef.caf", critical: true,
                                               userInfo: userInfo)
        #expect(specs == [expected])
        #expect(Materializer.specs(for: alarm, allocation: allocation, adding: [], after: Self.t0).isEmpty)
        #expect(Materializer.specs(for: alarm, allocation: allocation, adding: ["ztron.c.1.0"], after: Self.t0.addingTimeInterval(60)).isEmpty)
        #expect(Materializer.materialized(assigned, allocation: allocation) == 1 && Materializer.materialized(late, allocation: allocation) == 0)
        let weekly = Build.scheduled(.at("w", hour: 7, minute: 30).weekly(.monday, .wednesday))
        let weeklyAllocation = try SlotBudget.plan([try #require(Materializer.request(for: weekly))]).admit("w")
        let weeklySpecs = Materializer.specs(for: weekly, allocation: weeklyAllocation, adding: Set(weeklyAllocation.identifiers), after: Self.t0)
        #expect(weeklySpecs.map(\.identifier) == ["ztron.w.2.0", "ztron.w.4.0"])
        #expect(weeklySpecs.map(\.trigger) == [.weekly(weekday: .monday, hour: 7, minute: 30), .weekly(weekday: .wednesday, hour: 7, minute: 30)])
        #expect(weeklySpecs.allSatisfy { $0.soundFileName == nil && !$0.critical })
        let repeating = Build.scheduled(.every("r", .minutes(2))).enteringRepeatingMode()
        let repeatingAllocation = try SlotBudget.plan([try #require(Materializer.request(for: repeating))]).admit("r")
        let repeatingSpecs = Materializer.specs(for: repeating, allocation: repeatingAllocation, adding: ["ztron.r.0.0"], after: Self.t0)
        #expect(repeatingSpecs.map(\.trigger) == [.repeating(every: .minutes(2))] && repeatingSpecs[0].userInfo["ztron.occurrence"] == "0")
        let assignedRepeating = Materializer.assigning(repeatingAllocation, to: repeating, after: Self.t0, held: [])
        #expect(assignedRepeating.allSatisfy { $0.requestIdentifiers == ["ztron.r.0.0"] } && assignedRepeating.count == 24)
        #expect(Materializer.materialized(assignedRepeating, allocation: repeatingAllocation) == 1)
    }

    @Test func scheduledAlarmHelpers() {
        let alarm = Build.scheduled(.every("p", .minutes(1)).occurrences(2))
        #expect(alarm.isRecurring && Build.scheduled(.at("w", hour: 1, minute: 1).weekly(.sunday)).isRecurring)
        #expect(!Build.scheduled(.at("o", hour: 1, minute: 1)).isRecurring && !Build.scheduled(.countdown("c", .zero)).isRecurring)
        let firstFired = alarm.marking(fired: alarm.occurrences[0])
        #expect(alarm.nextOccurrence?.index == 1 && firstFired.nextOccurrence?.index == 2)
        #expect(firstFired.marking(fired: alarm.occurrences[1]).nextOccurrence == nil)
        let marked = alarm.enteringRepeatingMode().marking(fired: alarm.occurrences[0])
        #expect(marked.requestIdentifiers == ["ztron.p.0.0", "ztron.p.0.0"] && marked.droppingIdentifiers().requestIdentifiers.isEmpty)
        #expect(marked.enteringRepeatingMode().occurrences[0].fired && marked.enteringRepeatingMode().occurrences[1].requestIdentifiers == ["ztron.p.0.0"])
        #expect(alarm.with(liveActivityID: "x").liveActivityID == "x" && alarm.with(liveActivityID: "x").alarm == alarm.alarm)
        let moved = alarm.with(delivery: Ladder.delivery(rung: .alarmKit, authorization: .nothing, asset: .system, burstCount: 0, materialized: 1), alarmKitID: alarm.id.alarmKitUUID)
        #expect(moved.delivery.rung == .alarmKit && moved.alarmKitID == AlarmID("p").alarmKitUUID && moved.occurrences == alarm.occurrences)
    }

    static func specs() -> [NotificationRequestSpec] {
        let alarms = [
            Build.scheduled(.countdown("c", .minutes(1)).ringsUntilStopped(), asset: Build.asset),
            Build.scheduled(.at("w", hour: 6, minute: 0).weekly(.monday, .tuesday, .saturday), rung: .criticalNotification),
            Build.scheduled(.every("p", .seconds(45)).occurrences(30)),
            Build.scheduled(.every("r", .minutes(3))).enteringRepeatingMode(),
        ]
        let plan = SlotBudget.plan(alarms.compactMap(Materializer.request(for:)))
        return zip(alarms, plan.allocations).flatMap { alarm, allocation in
            Materializer.specs(for: alarm, allocation: allocation, adding: Set(allocation.identifiers), after: t0)
        }
    }

    @Test func materialisationIsDeterministic() async {
        let specs = Self.specs()
        let expectedCount = 5 + 3 + 24 + 1  // burst ceil(120 / 29.5), three weekdays, the look-ahead, one repeating trigger
        #expect(specs.count == expectedCount)
        for _ in 0 ..< 20 { #expect(Self.specs() == specs) }
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 8 { group.addTask { Self.specs() == specs } }
            var agreements = 0
            for await agreed in group where agreed { agreements += 1 }
            #expect(agreements == 8)
        }
    }
}
