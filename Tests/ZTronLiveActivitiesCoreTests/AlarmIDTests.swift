import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

@Suite struct AlarmIDTests {
    @Test func literalsAndSanitising() {
        let id: AlarmID = "pasta"
        #expect(id.rawValue == "pasta")
        #expect(id.description == "pasta")
        #expect(AlarmID("").rawValue.isEmpty == false)
        #expect(AlarmID("").rawValue != AlarmID("").rawValue)
        #expect(AlarmID.unique() != AlarmID.unique())
        #expect(UUID(uuidString: AlarmID.unique().rawValue) != nil)
        let long = String(repeating: "é", count: 100)   // 200 UTF-8 bytes
        let clipped = AlarmID(long)
        #expect(clipped.rawValue.utf8.count <= AlarmID.maximumBytes)
        #expect(clipped.rawValue.utf8.count == 128)
        #expect(clipped.rawValue.allSatisfy { $0 == "é" })
        let exact = String(repeating: "a", count: 128)
        #expect(AlarmID(exact).rawValue == exact)
    }

    @Test func truncationStopsOnAScalarBoundary() {
        let id = AlarmID(String(repeating: "a", count: 127) + "日")   // 127 + 3 bytes: the last scalar does not fit
        #expect(id.rawValue == String(repeating: "a", count: 127))
    }

    @Test func alarmKitUUIDIsDeterministicAndWellFormed() {
        let a = AlarmID("pasta").alarmKitUUID
        let b = AlarmID("pasta").alarmKitUUID
        #expect(a == b)
        #expect(a != AlarmID("tea").alarmKitUUID)
        #expect(a.uuid.6 & 0xF0 == 0x80)
        #expect(a.uuid.8 & 0xC0 == 0x80)
    }

    @Test func codableRoundTrip() throws {
        let id = AlarmID("pasta")
        let data = try JSONEncoder().encode(id)
        #expect(String(decoding: data, as: UTF8.self) == "\"pasta\"")
        #expect(try JSONDecoder().decode(AlarmID.self, from: data) == id)
        let decoded = try JSONDecoder().decode(AlarmID.self, from: Data("\"\"".utf8))
        #expect(decoded.rawValue.isEmpty == false)
    }
}

@Suite struct SpanTests {
    @Test(arguments: [(-5.0, 0.0), (.nan, 0), (.infinity, 0), (-.infinity, 0), (0, 0), (2.5, 2.5)])
    func sanitises(input: Double, expected: Double) {
        #expect(Span.seconds(input).seconds == expected)
    }

    @Test func constructorsAndArithmetic() {
        #expect(Span.minutes(2).seconds == 120)
        #expect(Span.hours(1).seconds == 3_600)
        #expect(Span.zero.seconds == 0)
        #expect(Span.hours(1) > .minutes(59))
        #expect(Span.seconds(5) - .seconds(10) == .zero)
        #expect(Span.seconds(5) + .seconds(10) == .seconds(15))
        #expect(Span.seconds(10) - .seconds(4) == .seconds(6))
    }

    @Test func codableSanitisesRestoredValues() throws {
        let data = try JSONEncoder().encode(Span.seconds(12.5))
        #expect(String(decoding: data, as: UTF8.self) == "12.5")
        #expect(try JSONDecoder().decode(Span.self, from: data) == .seconds(12.5))
        #expect(try JSONDecoder().decode(Span.self, from: Data("-7".utf8)) == .zero)
    }
}

@Suite struct WeekdayTests {
    @Test(arguments: Weekday.allCases)
    func calendarNumberingRoundTrips(day: Weekday) {
        #expect(Weekday(calendarWeekday: day.calendarWeekday) == day)
        #expect((1 ... 7).contains(day.calendarWeekday))
    }

    @Test(arguments: [0, 8, -1])
    func outsideOneToSevenIsNil(number: Int) {
        #expect(Weekday(calendarWeekday: number) == nil)
    }

    @Test func sundayIsOne() {
        #expect(Weekday.sunday.calendarWeekday == 1)
        #expect(Weekday.saturday.calendarWeekday == 7)
        #expect(Weekday.allCases.map(\.rawValue) == Array(1 ... 7), "Calendar numbering in declaration order (§4.2)")
    }
}

@Suite struct ScheduleAndRingingTests {
    @Test func kindPredicates() {
        #expect(Schedule.periodic(every: .seconds(5), from: nil, until: .never).isPeriodic)
        #expect(Schedule.countdown(.seconds(1)).isPeriodic == false)
        #expect(Ringing.untilStopped(timeout: .seconds(30)).isUntilStopped)
        #expect(Ringing.once.isUntilStopped == false)
    }

    @Test func scheduleCodableRoundTrip() throws {
        let schedules: [Schedule] = [
            .countdown(.minutes(3)), .fixed(Date(timeIntervalSince1970: 1_000)),
            .clock(hour: 7, minute: 30, repeatsOn: [.monday, .friday]),
            .periodic(every: .seconds(90), from: Date(timeIntervalSince1970: 50), until: .count(4)),
            .periodic(every: .seconds(90), from: nil, until: .date(Date(timeIntervalSince1970: 500))),
            .periodic(every: .seconds(90), from: nil, until: .never),
        ]
        for schedule in schedules {
            let data = try JSONEncoder().encode(schedule)
            #expect(try JSONDecoder().decode(Schedule.self, from: data) == schedule)
        }
    }
}
