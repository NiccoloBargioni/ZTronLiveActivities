import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

@Suite struct AlarmIDTests {
    @Test func literalsAndSanitising() {
        let id: AlarmID = "pasta"
        #expect(id.rawValue == "pasta")
        #expect(AlarmID("").rawValue.isEmpty == false)
        #expect(AlarmID("").rawValue != AlarmID("").rawValue)
        let long = String(repeating: "é", count: 100)   // 200 UTF-8 bytes
        let clipped = AlarmID(long)
        #expect(clipped.rawValue.utf8.count <= AlarmID.maximumBytes)
        #expect(clipped.rawValue.utf8.count == 128)
        #expect(clipped.rawValue.allSatisfy { $0 == "é" })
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
    }
}

@Suite struct SpanTests {
    @Test func sanitisesAndCompares() {
        #expect(Span.seconds(-5) == .zero)
        #expect(Span.seconds(.nan) == .zero)
        #expect(Span.minutes(2).seconds == 120)
        #expect(Span.hours(1) > .minutes(59))
        #expect(Span.seconds(5) - .seconds(10) == .zero)
        #expect(Span.seconds(5) + .seconds(10) == .seconds(15))
    }
}

@Suite struct AlarmChainTests {
    @Test func constructorsAndVerbs() {
        let alarm = Alarm.countdown("pasta", .minutes(10))
            .titled(String(repeating: "x", count: 200))
            .sound(.bundled("ding.mp3"))
            .ringsUntilStopped(timeout: .hours(5))
            .liveActivity()
            .artwork(String(repeating: "a", count: 100))
        #expect(alarm.id == "pasta")
        #expect(alarm.schedule == .countdown(.minutes(10)))
        #expect(alarm.title.count == Alarm.titleLimit)
        #expect(alarm.ringing == .untilStopped(timeout: .minutes(10)))
        #expect(alarm.wantsLiveActivity)
        #expect(alarm.artworkName?.count == Alarm.artworkNameLimit)
        #expect(alarm.ringsOnce().ringing == .once)
    }

    @Test func inapplicableVerbsAreNoOps() {
        let countdown = Alarm.countdown("c", .minutes(1))
        #expect(countdown.weekly(.monday) == countdown)
        #expect(countdown.ending(at: Date()) == countdown)
        #expect(countdown.occurrences(3) == countdown)
        let clock = Alarm.at("k", hour: 7, minute: 30)
        #expect(clock.weekly() == clock)
        #expect(clock.weekly(.monday, .friday).schedule == .clock(hour: 7, minute: 30, repeatsOn: [.monday, .friday]))
        let periodic = Alarm.every("p", .seconds(0.2))
        #expect(periodic.schedule == .periodic(every: .seconds(1), from: nil, until: .never))
        #expect(periodic.occurrences(0).schedule == .periodic(every: .seconds(1), from: nil, until: .count(1)))
    }

    @Test func startingAtConvertsCountdowns() {
        let date = Date(timeIntervalSince1970: 1_000)
        let alarm = Alarm.countdown("c", .seconds(30)).starting(at: date)
        #expect(alarm.schedule == .fixed(date.addingTimeInterval(30)))
        let periodic = Alarm.every("p", .minutes(1)).starting(at: date).ending(at: date.addingTimeInterval(600))
        #expect(periodic.schedule == .periodic(every: .minutes(1), from: date, until: .date(date.addingTimeInterval(600))))
    }
}
