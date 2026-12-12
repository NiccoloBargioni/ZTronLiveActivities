import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-SCH-1 (clock, DST) and T-SCH-2 (periodic) fixtures for `Occurrences.next` (SPEC §4.3).
@Suite struct OccurrencesTests {
    static let now = Fixtures.date(2026, 6, 15, 12, 0)
    static let utc = Fixtures.utc

    static func next(_ schedule: Schedule, after now: Date = now, scheduledAt: Date = now, calendar: Calendar = utc,
                     limit: Int = 5) -> [Date] {
        Occurrences.next(after: now, for: schedule, scheduledAt: scheduledAt, calendar: calendar, limit: limit)
    }

    // MARK: Countdown and fixed

    @Test func countdownFiresOnceAfterScheduling() {
        #expect(Self.next(.countdown(.minutes(10))) == [Self.now.addingTimeInterval(600)])
        #expect(Self.next(.countdown(.minutes(10)), after: Self.now.addingTimeInterval(600)) == [])
        #expect(Self.next(.countdown(.zero)) == [])
        #expect(Self.next(.countdown(.zero), after: Self.now.addingTimeInterval(-1)) == [Self.now])
        #expect(Self.next(.countdown(.minutes(10)), limit: 0) == [])
    }

    @Test func fixedFiresOnceAtItsDate() {
        let date = Self.now.addingTimeInterval(3_600)
        #expect(Self.next(.fixed(date)) == [date])
        #expect(Self.next(.fixed(date), after: date) == [])
        #expect(Self.next(.fixed(Self.now.addingTimeInterval(-1))) == [])
    }

    // MARK: Clock

    @Test func clockOneShotReturnsOneDate() {
        let schedule = Schedule.clock(hour: 7, minute: 30, repeatsOn: [])
        #expect(Self.next(schedule, limit: 5) == [Fixtures.date(2026, 6, 16, 7, 30)])
        #expect(Self.next(schedule, after: Fixtures.date(2026, 6, 16, 7, 29, 59)) == [Fixtures.date(2026, 6, 16, 7, 30)])
        #expect(Self.next(schedule, after: Fixtures.date(2026, 6, 16, 7, 30)) == [Fixtures.date(2026, 6, 17, 7, 30)])
        // 12:00Z is 14:00 CEST, so the next 13:00 CEST is tomorrow at 11:00Z.
        #expect(Self.next(.clock(hour: 13, minute: 0, repeatsOn: []), calendar: Fixtures.rome) == [Fixtures.date(2026, 6, 16, 11, 0)])
    }

    @Test func clockWeeklyFiltersByWeekday() {
        // 2026-06-15 is a Monday.
        let schedule = Schedule.clock(hour: 9, minute: 0, repeatsOn: [.monday, .thursday])
        #expect(Self.next(schedule, limit: 3) == [Fixtures.date(2026, 6, 18, 9, 0), Fixtures.date(2026, 6, 22, 9, 0), Fixtures.date(2026, 6, 25, 9, 0)])
        #expect(Self.next(.clock(hour: 9, minute: 0, repeatsOn: [.sunday]), limit: 2) == [Fixtures.date(2026, 6, 21, 9, 0), Fixtures.date(2026, 6, 28, 9, 0)])
        #expect(Self.next(.clock(hour: 9, minute: 0, repeatsOn: Set(Weekday.allCases)), limit: 2) == [Fixtures.date(2026, 6, 16, 9, 0), Fixtures.date(2026, 6, 17, 9, 0)])
        #expect(Self.next(schedule, limit: 0) == [])
    }

    @Test(arguments: [(25, 61, 23, 59), (-3, -9, 0, 0), (24, 60, 23, 59), (7, 30, 7, 30)])
    func clockClampsHourAndMinute(hour: Int, minute: Int, expectedHour: Int, expectedMinute: Int) {
        let dates = Self.next(.clock(hour: hour, minute: minute, repeatsOn: []))
        #expect(dates.count == 1)
        let parts = Self.utc.dateComponents([.hour, .minute, .second], from: dates[0])
        #expect(parts.hour == expectedHour && parts.minute == expectedMinute && parts.second == 0)
    }

    @Test(arguments: [Date(timeIntervalSinceReferenceDate: 1e15), Date(timeIntervalSinceReferenceDate: .infinity),
                      Date(timeIntervalSinceReferenceDate: .nan)])
    func clockEndsWhereTheCalendarGivesUp(now: Date) {
        #expect(Self.next(.clock(hour: 7, minute: 30, repeatsOn: []), after: now) == [])
        #expect(Self.next(.clock(hour: 7, minute: 30, repeatsOn: [.monday]), after: now) == [])
    }

    // MARK: Clock across the 2026 DST transitions (Appendix C-4)

    @Test func romeSpringForwardShiftsTheMissingTime() {
        // 2026-03-29 02:00 CET → 03:00 CEST: 02:30 does not exist and resolves to 03:30 CEST (01:30Z).
        let dates = Self.next(.clock(hour: 2, minute: 30, repeatsOn: []), after: Fixtures.date(2026, 3, 28, 11, 0), calendar: Fixtures.rome)
        #expect(dates == [Fixtures.date(2026, 3, 29, 1, 30)])
        let parts = Fixtures.rome.dateComponents([.hour, .minute], from: dates[0])
        #expect(parts.hour == 3 && parts.minute == 30)
        let weekly = Self.next(.clock(hour: 2, minute: 30, repeatsOn: [.sunday]), after: Fixtures.date(2026, 3, 22, 12, 0), calendar: Fixtures.rome, limit: 2)
        #expect(weekly == [Fixtures.date(2026, 3, 29, 1, 30), Fixtures.date(2026, 4, 5, 0, 30)])
        let edge = Self.next(.clock(hour: 2, minute: 0, repeatsOn: [.sunday, .monday]), after: Fixtures.date(2026, 3, 28, 11, 0), calendar: Fixtures.rome, limit: 2)
        #expect(edge == [Fixtures.date(2026, 3, 29, 1, 0), Fixtures.date(2026, 3, 30, 0, 0)])
    }

    @Test func romeFallBackFiresTheFirstOccurrence() {
        // 2026-10-25 03:00 CEST → 02:00 CET: 02:30 happens twice (00:30Z and 01:30Z); the first counts.
        let dates = Self.next(.clock(hour: 2, minute: 30, repeatsOn: []), after: Fixtures.date(2026, 10, 24, 11, 0), calendar: Fixtures.rome)
        #expect(dates == [Fixtures.date(2026, 10, 25, 0, 30)])
        let week = Self.next(.clock(hour: 2, minute: 30, repeatsOn: Set(Weekday.allCases)), after: Fixtures.date(2026, 10, 24, 11, 0), calendar: Fixtures.rome, limit: 3)
        #expect(week == [Fixtures.date(2026, 10, 25, 0, 30), Fixtures.date(2026, 10, 26, 1, 30), Fixtures.date(2026, 10, 27, 1, 30)])
        // From between the two 02:30s only the second is still ahead.
        let between = Self.next(.clock(hour: 2, minute: 30, repeatsOn: []), after: Fixtures.date(2026, 10, 25, 0, 31), calendar: Fixtures.rome)
        #expect(between == [Fixtures.date(2026, 10, 25, 1, 30)])
    }

    @Test func newYorkTransitions() {
        // 2026-03-08 02:00 EST → 03:00 EDT; 2026-11-01 02:00 EDT → 01:00 EST.
        let spring = Self.next(.clock(hour: 2, minute: 30, repeatsOn: []), after: Fixtures.date(2026, 3, 7, 17, 0), calendar: Fixtures.newYork)
        #expect(spring == [Fixtures.date(2026, 3, 8, 7, 30)])
        let springWeek = Self.next(.clock(hour: 2, minute: 30, repeatsOn: [.sunday, .monday]), after: Fixtures.date(2026, 3, 7, 17, 0), calendar: Fixtures.newYork, limit: 2)
        #expect(springWeek == [Fixtures.date(2026, 3, 8, 7, 30), Fixtures.date(2026, 3, 9, 6, 30)])
        let fall = Self.next(.clock(hour: 1, minute: 30, repeatsOn: Set(Weekday.allCases)), after: Fixtures.date(2026, 10, 31, 17, 0), calendar: Fixtures.newYork, limit: 3)
        #expect(fall == [Fixtures.date(2026, 11, 1, 5, 30), Fixtures.date(2026, 11, 2, 6, 30), Fixtures.date(2026, 11, 3, 6, 30)])
    }

    // MARK: Periodic

    @Test func periodicStartsOneIntervalAfterTheOrigin() {
        let schedule = Schedule.periodic(every: .minutes(1), from: nil, until: .never)
        #expect(Self.next(schedule, limit: 3) == [60, 120, 180].map { Self.now.addingTimeInterval($0) })
        let origin = Self.now.addingTimeInterval(1_000)
        #expect(Self.next(.periodic(every: .minutes(1), from: origin, until: .never), limit: 2) == [origin.addingTimeInterval(60), origin.addingTimeInterval(120)])
        #expect(Self.next(schedule, limit: 0) == [])
    }

    @Test func periodicSkipsPastOccurrencesWhichStillCount() {
        let origin = Self.now.addingTimeInterval(-1_000)   // occurrences at -940, -880, …, -40, +20, +80
        let unbounded = Schedule.periodic(every: .minutes(1), from: origin, until: .never)
        #expect(Self.next(unbounded, limit: 2) == [Self.now.addingTimeInterval(20), Self.now.addingTimeInterval(80)])
        #expect(Self.next(.periodic(every: .minutes(1), from: origin, until: .count(16)), limit: 5) == [])
        #expect(Self.next(.periodic(every: .minutes(1), from: origin, until: .count(17)), limit: 5) == [Self.now.addingTimeInterval(20)])
        #expect(Self.next(.periodic(every: .minutes(1), from: origin, until: .count(0)), limit: 5) == [])
        #expect(Self.next(.periodic(every: .minutes(1), from: Self.now, until: .count(-3)), limit: 5) == [Self.now.addingTimeInterval(60)])
    }

    @Test func periodicDateBoundStopsAtTheLastOccurrenceAtOrBeforeIt() {
        let schedule = Schedule.periodic(every: .minutes(1), from: nil, until: .date(Self.now.addingTimeInterval(180)))
        #expect(Self.next(schedule, limit: 10) == [60, 120, 180].map { Self.now.addingTimeInterval($0) })
        #expect(Self.next(.periodic(every: .minutes(1), from: nil, until: .date(Self.now.addingTimeInterval(179))), limit: 10).count == 2)
        #expect(Self.next(.periodic(every: .minutes(1), from: nil, until: .date(Self.now)), limit: 10) == [])
    }

    @Test func periodicClampsTheIntervalToOneSecond() {
        #expect(Self.next(.periodic(every: .seconds(0.2), from: nil, until: .never), limit: 2) == [Self.now.addingTimeInterval(1), Self.now.addingTimeInterval(2)])
        #expect(Self.next(.periodic(every: .zero, from: nil, until: .never), limit: 1) == [Self.now.addingTimeInterval(1)])
    }

    @Test func periodicFarOutsideRepresentableTimeIsFinished() {
        let origin = Date(timeIntervalSinceReferenceDate: 0)
        #expect(Self.next(.periodic(every: .seconds(1), from: origin, until: .never), after: Date(timeIntervalSinceReferenceDate: 2e15)) == [])
        #expect(Self.next(.periodic(every: .seconds(1), from: origin, until: .never), after: Date(timeIntervalSinceReferenceDate: .infinity)) == [])
        #expect(Self.next(.periodic(every: .seconds(1), from: Date(timeIntervalSinceReferenceDate: .nan), until: .never)) == [])
        // A gigantic interval reaches a non-finite date on the second step: the sequence ends there.
        #expect(Self.next(.periodic(every: .seconds(1e308), from: origin, until: .never), limit: 3).count == 1)
    }

    @Test func periodicFromFarInThePastIsStillExact() {
        let origin = Date(timeIntervalSinceReferenceDate: 0)
        let every = Span.seconds(7.25)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000.4)
        let dates = Self.next(.periodic(every: every, from: origin, until: .never), after: now, limit: 3)
        #expect(dates.count == 3)
        #expect(dates.allSatisfy { $0 > now })
        #expect(dates.first.map { $0.addingTimeInterval(-7.25) <= now } == true)
        #expect(zip(dates, dates.dropFirst()).allSatisfy { abs($1.timeIntervalSince($0) - 7.25) < 1e-6 })
        // The 110 344 828th step: the closed form and the walk agree on the exact instant.
        let step = (now.timeIntervalSince(origin) / 7.25).rounded(.down) + 1
        #expect(dates[0] == origin.addingTimeInterval(step * 7.25))
    }
}
