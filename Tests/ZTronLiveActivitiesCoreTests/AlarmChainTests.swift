import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// Every constructor and chain verb of `Alarm` (SPEC §4.2) and the totality rule I-3.
@Suite struct AlarmChainTests {
    static let date = Date(timeIntervalSince1970: 1_700_000_000)
    static let kinds: [Alarm] = [
        .countdown("c", .minutes(1)), .at("f", date), .at("k", hour: 7, minute: 30), .every("p", .minutes(5)),
    ]

    @Test func constructors() {
        #expect(Alarm.countdown("c", .minutes(10)).schedule == .countdown(.minutes(10)))
        #expect(Alarm.at("f", Self.date).schedule == .fixed(Self.date))
        #expect(Alarm.at("k", hour: 7, minute: 30).schedule == .clock(hour: 7, minute: 30, repeatsOn: []))
        #expect(Alarm.every("p", .minutes(5)).schedule == .periodic(every: .minutes(5), from: nil, until: .never))
        #expect(Alarm.every("p", .seconds(0.2)).schedule == .periodic(every: .seconds(1), from: nil, until: .never))
        let generated = [Alarm.countdown(.seconds(1)), .at(Self.date), .at(hour: 1, minute: 2), .every(.seconds(1))]
        #expect(Set(generated.map(\.id)).count == 4)
        #expect(generated.allSatisfy { UUID(uuidString: $0.id.rawValue) != nil })
    }

    @Test func defaults() {
        let alarm = Alarm.countdown("c", .minutes(1))
        #expect(alarm.title == "")
        #expect(alarm.subtitle == "")
        #expect(alarm.sound == .system)
        #expect(alarm.ringing == .once)
        #expect(alarm.wantsLiveActivity == false)
        #expect(alarm.artworkName == nil)
    }

    @Test func textVerbsClipToTheirLimits() {
        let alarm = Alarm.countdown("c", .minutes(1))
            .titled(String(repeating: "x", count: 200))
            .subtitled(String(repeating: "y", count: 121))
            .artwork(String(repeating: "a", count: 100))
        #expect(alarm.title.count == Alarm.titleLimit)
        #expect(alarm.subtitle.count == Alarm.titleLimit)
        #expect(alarm.artworkName?.count == Alarm.artworkNameLimit)
        let short = alarm.titled("Pasta").subtitled("al dente").artwork("pot")
        #expect(short.title == "Pasta")
        #expect(short.subtitle == "al dente")
        #expect(short.artworkName == "pot")
        #expect(short.artwork(nil).artworkName == nil)
        #expect(Alarm.clip("日本語", to: 2) == "日本")
    }

    @Test func soundAndLiveActivityVerbs() {
        let url = URL(fileURLWithPath: "/tmp/ding.wav")
        let alarm = Alarm.countdown("c", .minutes(1))
        #expect(alarm.sound(.bundled("ding.mp3")).sound == .bundled("ding.mp3"))
        #expect(alarm.sound(.file(url)).sound == .file(url))
        #expect(alarm.sound(.pcm(.mono())).sound == .pcm(.mono()))
        #expect(alarm.sound(.prepared(.system)).sound == .prepared(.system))
        #expect(alarm.liveActivity().wantsLiveActivity)
        #expect(alarm.liveActivity().noLiveActivity().wantsLiveActivity == false)
    }

    @Test(arguments: [(Span.hours(5), Span.minutes(10)), (.seconds(1), .seconds(10)), (.minutes(3), .minutes(3)),
                      (.zero, .seconds(10)), (.minutes(10), .minutes(10)), (.seconds(10), .seconds(10))])
    func ringingClampsTheTimeout(requested: Span, expected: Span) {
        let alarm = Alarm.countdown("c", .minutes(1)).ringsUntilStopped(timeout: requested)
        #expect(alarm.ringing == .untilStopped(timeout: expected))
        #expect(alarm.ringsOnce().ringing == .once)
    }

    @Test func ringingDefaultTimeoutIsTwoMinutes() {
        #expect(Alarm.countdown("c", .minutes(1)).ringsUntilStopped().ringing == .untilStopped(timeout: .minutes(2)))
    }

    @Test func weeklyOnClock() {
        let clock = Alarm.at("k", hour: 7, minute: 30)
        #expect(clock.weekly() == clock)
        #expect(clock.weekly(.monday, .friday).schedule == .clock(hour: 7, minute: 30, repeatsOn: [.monday, .friday]))
        #expect(clock.weekly(.monday, .monday).schedule == .clock(hour: 7, minute: 30, repeatsOn: [.monday]))
        #expect(clock.weekly(.monday).weekly(.sunday).schedule == .clock(hour: 7, minute: 30, repeatsOn: [.sunday]))
        #expect(clock.weekly(.monday).weekly() == clock.weekly(.monday))
    }

    @Test func startingAtConvertsCountdownsAndMovesPeriodicOrigins() {
        let alarm = Alarm.countdown("c", .seconds(30)).starting(at: Self.date)
        #expect(alarm.schedule == .fixed(Self.date.addingTimeInterval(30)))
        let periodic = Alarm.every("p", .minutes(1)).starting(at: Self.date).ending(at: Self.date.addingTimeInterval(600))
        #expect(periodic.schedule == .periodic(every: .minutes(1), from: Self.date, until: .date(Self.date.addingTimeInterval(600))))
        #expect(periodic.occurrences(3).schedule == .periodic(every: .minutes(1), from: Self.date, until: .count(3)))
        #expect(periodic.occurrences(0).schedule == .periodic(every: .minutes(1), from: Self.date, until: .count(1)))
        #expect(Alarm.every("p", .minutes(1)).occurrences(2).starting(at: Self.date).schedule
                == .periodic(every: .minutes(1), from: Self.date, until: .count(2)))
    }

    @Test(arguments: kinds)
    func inapplicableVerbsReturnSelf(alarm: Alarm) {
        let isClock = { if case .clock = alarm.schedule { return true } else { return false } }()
        let isPeriodic = alarm.schedule.isPeriodic
        let isCountdown = { if case .countdown = alarm.schedule { return true } else { return false } }()
        #expect((alarm.weekly(.monday) == alarm) == !isClock)
        #expect((alarm.starting(at: Self.date) == alarm) == !(isPeriodic || isCountdown))
        #expect((alarm.ending(at: Self.date) == alarm) == !isPeriodic)
        #expect((alarm.occurrences(3) == alarm) == !isPeriodic)
        #expect(alarm.weekly() == alarm)
    }

    @Test(arguments: kinds)
    func everyVerbIsTotalOnEveryKind(alarm: Alarm) {
        let result = alarm.titled("t").subtitled("s").sound(.bundled("a.caf")).ringsUntilStopped().ringsOnce()
            .weekly(.tuesday).starting(at: Self.date).ending(at: Self.date).occurrences(2).liveActivity()
            .noLiveActivity().artwork("x").artwork(nil)
        #expect(result.id == alarm.id)
        #expect(result.title == "t")
        #expect(result.ringing == .once)
    }

    @Test func valueSemantics() {
        let a = Alarm.countdown("pasta", .minutes(10)).sound(.bundled("ding.mp3")).ringsUntilStopped()
        let b = Alarm.countdown("pasta", .minutes(10)).sound(.bundled("ding.mp3")).ringsUntilStopped()
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
        #expect(a.titled("x") != a)
        #expect(a.id == a.titled("x").id)
    }
}
