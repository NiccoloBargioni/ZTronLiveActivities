import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// 10 000 seeded random chains (SPEC §13.2 P1): invariants I-1 … I-3 and value determinism hold for every one.
@Suite struct ChainPropertyTests {
    enum Step: Hashable {
        case titled(String), subtitled(String), sound(AlarmSound), ringsUntilStopped(Span), ringsOnce
        case weekly([Weekday]), starting(Date), ending(Date), occurrences(Int), liveActivity, noLiveActivity, artwork(String?)

        func apply(to alarm: Alarm) -> Alarm {
            switch self {
            case .titled(let text): return alarm.titled(text)
            case .subtitled(let text): return alarm.subtitled(text)
            case .sound(let sound): return alarm.sound(sound)
            case .ringsUntilStopped(let timeout): return alarm.ringsUntilStopped(timeout: timeout)
            case .ringsOnce: return alarm.ringsOnce()
            case .weekly(let days):
                switch days.count {
                case 0: return alarm.weekly()
                case 1: return alarm.weekly(days[0])
                case 2: return alarm.weekly(days[0], days[1])
                default: return alarm.weekly(days[0], days[1], days[2])
                }
            case .starting(let date): return alarm.starting(at: date)
            case .ending(let date): return alarm.ending(at: date)
            case .occurrences(let count): return alarm.occurrences(count)
            case .liveActivity: return alarm.liveActivity()
            case .noLiveActivity: return alarm.noLiveActivity()
            case .artwork(let name): return alarm.artwork(name)
            }
        }
    }

    static let alphabet: [Character] = ["a", "Z", "é", "日", "🙂", " ", "."]

    static func text(_ rng: inout SplitMix64) -> String {
        String((0 ..< Int.random(in: 0 ... 200, using: &rng)).map { _ in alphabet[Int.random(in: 0 ..< alphabet.count, using: &rng)] })
    }

    static func date(_ rng: inout SplitMix64) -> Date {
        Date(timeIntervalSince1970: Double(Int.random(in: 0 ... 4_000_000_000, using: &rng)))
    }

    static func span(_ rng: inout SplitMix64) -> Span {
        [Span.seconds(Double.random(in: -100 ... 100_000, using: &rng)), .minutes(Double.random(in: 0 ... 60, using: &rng)), .zero,
         .seconds(.nan), .hours(Double.random(in: 0 ... 3, using: &rng))][Int.random(in: 0 ..< 5, using: &rng)]
    }

    static func root(_ rng: inout SplitMix64) -> Alarm {
        let id = AlarmID(text(&rng))
        switch Int.random(in: 0 ..< 4, using: &rng) {
        case 0: return .countdown(id, span(&rng))
        case 1: return .at(id, date(&rng))
        case 2: return .at(id, hour: Int.random(in: -2 ... 25, using: &rng), minute: Int.random(in: -2 ... 61, using: &rng))
        default: return .every(id, span(&rng))
        }
    }

    static func step(_ rng: inout SplitMix64) -> Step {
        switch Int.random(in: 0 ..< 12, using: &rng) {
        case 0: return .titled(text(&rng))
        case 1: return .subtitled(text(&rng))
        case 2: return .sound([AlarmSound.system, .bundled("ding.mp3"), .file(URL(fileURLWithPath: "/tmp/d.wav")), .prepared(.system)][Int.random(in: 0 ..< 4, using: &rng)])
        case 3: return .ringsUntilStopped(span(&rng))
        case 4: return .ringsOnce
        case 5: return .weekly((0 ..< Int.random(in: 0 ... 3, using: &rng)).map { _ in Weekday.allCases[Int.random(in: 0 ..< 7, using: &rng)] })
        case 6: return .starting(date(&rng))
        case 7: return .ending(date(&rng))
        case 8: return .occurrences(Int.random(in: -3 ... 50, using: &rng))
        case 9: return .liveActivity
        case 10: return .noLiveActivity
        default: return .artwork(Bool.random(using: &rng) ? text(&rng) : nil)
        }
    }

    static func check(_ alarm: Alarm) {
        #expect(!alarm.id.rawValue.isEmpty && alarm.id.rawValue.utf8.count <= 128)                       // I-1
        #expect(alarm.title.count <= 120 && alarm.subtitle.count <= 120 && (alarm.artworkName?.count ?? 0) <= 64)   // I-2
        if case .untilStopped(let timeout) = alarm.ringing { #expect(Alarm.timeoutRange.contains(timeout)) }
        if case .periodic(let every, _, let until) = alarm.schedule {
            #expect(every >= .seconds(1))
            if case .count(let count) = until { #expect(count >= 1) }
        }
    }

    /// I-3: a verb that does not apply to the schedule kind returns `self`.
    static func checkTotality(before: Alarm, step: Step, after: Alarm) {
        let periodic = before.schedule.isPeriodic
        let clock: Bool = { if case .clock = before.schedule { return true } else { return false } }()
        let countdown: Bool = { if case .countdown = before.schedule { return true } else { return false } }()
        switch step {
        case .weekly(let days): if !clock || days.isEmpty { #expect(after == before) }
        case .starting: if !(periodic || countdown) { #expect(after == before) }
        case .ending, .occurrences: if !periodic { #expect(after == before) }
        default: break
        }
        #expect(after.id == before.id)
    }

    @Test func tenThousandSeededChainsHoldTheInvariants() {
        var rng = SplitMix64()
        var kinds: Set<String> = []
        for _ in 0 ..< 10_000 {
            let root = Self.root(&rng)
            let steps = (0 ..< Int.random(in: 0 ... 12, using: &rng)).map { _ in Self.step(&rng) }
            var alarm = root
            Self.check(alarm)
            for step in steps {
                let next = step.apply(to: alarm)
                Self.check(next)
                Self.checkTotality(before: alarm, step: step, after: next)
                alarm = next
            }
            let replay = steps.reduce(root) { $1.apply(to: $0) }
            #expect(replay == alarm)
            #expect(replay.hashValue == alarm.hashValue)
            kinds.insert(String(describing: alarm.schedule).prefix(8).description)
        }
        #expect(kinds.count >= 4)
    }
}
