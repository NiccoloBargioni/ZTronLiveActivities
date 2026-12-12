import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-DET-1 (SPEC R-23): occurrences, budget plans, digests and AlarmKit ids are identical across repeated calls and
/// across concurrent tasks.
@Suite struct DeterminismTests {
    static let now = Fixtures.date(2026, 3, 27, 9, 15)

    static func occurrences() -> [[Date]] {
        let schedules: [Schedule] = [
            .clock(hour: 2, minute: 30, repeatsOn: [.sunday, .wednesday]),
            .periodic(every: .seconds(7.25), from: now.addingTimeInterval(-1e7), until: .count(2_000_000)),
            .countdown(.minutes(3)), .fixed(now.addingTimeInterval(1)),
        ]
        return schedules.map { Occurrences.next(after: now, for: $0, scheduledAt: now, calendar: Fixtures.rome, limit: 12) }
    }

    static func plan() -> SlotBudget {
        var requests: [SlotBudget.Request] = []
        for n in 0 ..< 20 {
            let start = now.addingTimeInterval(Double(n * 37))
            requests.append(SlotBudget.Request(id: AlarmID("a\(n)"), shape: .oneShot(ringing: .untilStopped(timeout: .minutes(2)), notificationDuration: .seconds(29.5)),
                                               fires: [.init(index: 1, date: start)]))
            requests.append(SlotBudget.Request(id: AlarmID("p\(n)"), shape: .lookAhead,
                                               fires: (1 ... 24).map { .init(index: $0, date: start.addingTimeInterval(Double($0) * 60)) }))
        }
        return SlotBudget.plan(requests)
    }

    static let track = PCMTrack.stereo(sampleRate: 8_000).appendingSine(frequency: 440, duration: .seconds(0.5)).appendingSilence(.seconds(0.1))

    static func digests() -> [String] {
        [SoundDigest.hex16(of: Data("ding".utf8)), SoundDigest.hex16(of: track), AlarmID("pasta").alarmKitUUID.uuidString]
    }

    @Test func repeatedCallsAgree() {
        let dates = Self.occurrences()
        let plan = Self.plan()
        let digests = Self.digests()
        for _ in 0 ..< 20 {
            #expect(Self.occurrences() == dates)
            #expect(Self.plan() == plan)
            #expect(Self.digests() == digests)
        }
        #expect(dates.allSatisfy { !$0.isEmpty })
        #expect(plan.remaining == 0)
        #expect(digests[0].count == 16 && digests[1].count == 16)
        #expect(digests[0].allSatisfy { $0.isHexDigit } && digests[1].allSatisfy { $0.isHexDigit })
        #expect(digests[0] != digests[1])
    }

    @Test func digestsSeparateDifferentTracks() {
        #expect(SoundDigest.hex16(of: Self.track) != SoundDigest.hex16(of: Self.track.repeated(2)))
        #expect(SoundDigest.hex16(of: Self.track) != SoundDigest.hex16(of: PCMTrack.mono(sampleRate: 8_000).appending(Self.track.samples)))
        #expect(SoundDigest.hex16(of: Data()) == "e3b0c44298fc1c14")
    }

    @Test func concurrentTasksAgree() async {
        let dates = Self.occurrences()
        let plan = Self.plan()
        let digests = Self.digests()
        await withTaskGroup(of: Bool.self) { group in
            for n in 0 ..< 24 {
                group.addTask {
                    switch n % 3 {
                    case 0: return Self.occurrences() == dates
                    case 1: return Self.plan() == plan
                    default: return Self.digests() == digests
                    }
                }
            }
            var agreements = 0
            for await agreed in group where agreed { agreements += 1 }
            #expect(agreements == 24)
        }
    }
}
