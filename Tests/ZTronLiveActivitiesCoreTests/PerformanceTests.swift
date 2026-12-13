import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// SPEC §11 host budgets (R-26, P9): T-PRF-1, T-PRF-4, T-PRF-5, T-PRF-7. `swift test -c release --filter Performance`
/// asserts them (median of 5 after 1 warm-up); the debug cheap loop prints the medians without asserting
/// (`Measure.asserts`). T-PRF-2/3/6 run hosted on the simulator (`Tests/ZTronLiveActivitiesTests/PerformanceHostedTests.swift`),
/// T-PRF-8 is device-only (Appendix E-1, `Documentation/probes.md`).
@Suite("Performance", .serialized)
struct PerformanceTests {
    static let t0 = Harness.t0

    /// T-PRF-1 (R-14): `cancel(id)` issued the way `AlarmCenter.cancel` issues it (SPEC §6.1, §12.1: a `.userInitiated`
    /// task that awaits the engine, so the call returns at once). The fakes record when `remove(identifiers:)` (rung D)
    /// and `clock.cancel` (rung A) are called (§11): the call returns within 1 ms and the system removal is issued within
    /// 50 ms of that return. Each run's task is awaited before the next run starts.
    @Test func cancelIssuesTheSystemRemovalWithin50ms() async throws {
        try await withHarness { h in
            let notification = try await Self.cancelLatency(h, prefix: "prf1-d", rung: .notification) { h.notifications.removalTimes }
            budget("T-PRF-1 cancel returns (rung D)", median: notification.call, limit: 1)
            budget("T-PRF-1 cancel → remove(identifiers:) after the return (rung D)", median: notification.issued, limit: 50)

            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let clock = try await Self.cancelLatency(h, prefix: "prf1-a", rung: .alarmKit) { h.clock.cancelTimes }
            budget("T-PRF-1 cancel returns (rung A)", median: clock.call, limit: 1)
            budget("T-PRF-1 cancel → clock.cancel after the return (rung A)", median: clock.issued, limit: 50)
        }
    }

    /// Medians (5 runs after 1 warm-up) of the fire-and-forget call's return time and of the time from that return to
    /// the first removal the fake recorded after it; a removal recorded before the call returned counts as 0 ms.
    static func cancelLatency(_ h: Harness, prefix: String, rung: DeliveryRung,
                              recorded: () -> [UInt64]) async throws -> (call: Double, issued: Double) {
        var calls: [Double] = [], issued: [Double] = []
        for run in 0 ..< 6 {
            let id = AlarmID("\(prefix)-\(run)")
            let ticket = try await h.engine.schedule(.countdown(id, .minutes(10 + Double(run))).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == rung)
            let before = recorded().count
            let engine = h.engine
            let start = DispatchTime.now().uptimeNanoseconds
            let task = Task(priority: .userInitiated) { await engine.cancel(id) }   // what AlarmCenter.cancel does (§6.2)
            let returned = DispatchTime.now().uptimeNanoseconds
            await task.value
            let times = recorded()
            #expect(times.count > before, "cancel issues the system removal")
            #expect(await h.engine.ticket(id) == nil)
            guard run > 0, times.count > before else { continue }
            calls.append(Double(returned - start) / 1_000_000)
            issued.append(max(0, Double(times[before]) - Double(returned)) / 1_000_000)
        }
        return (Measure.median(calls), Measure.median(issued))
    }

    /// T-PRF-4 (R-04): a 30 s stereo `PCMTrack` rendered in code and prepared (digest, 29.5 s 16-bit notification CAF,
    /// float32 playback CAF) into a fresh store.
    @Test func thirtySecondStereoRenderAndWriteWithin300ms() throws {
        let median = try Measure.median { run -> Double in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-prf4-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = SoundStore(storageURL: root)
            return try Measure.milliseconds {
                let track = PCMTrack.stereo().appendingSine(frequency: 440 + Double(run), duration: .seconds(30))
                let asset = try SoundPipeline.prepare(.pcm(track), in: store)
                #expect(asset.duration == .seconds(30) && asset.notificationDuration == SoundPipeline.notificationLimit)
                #expect(store.exists(store.notificationURL(for: asset.digest)) && store.exists(store.playbackURL(for: asset.digest)))
            }
        }
        budget("T-PRF-4 PCMTrack 30 s stereo render + CAF write", median: median, limit: 300)
    }

    /// T-PRF-5 (R-19): the registry with 100 alarms × 24 occurrences, saved and loaded.
    @Test func registrySaveAndLoadOf100AlarmsWithin20msEach() throws {
        let alarms = (0 ..< 100).map { i -> ScheduledAlarm in
            let id = AlarmID("prf5-\(i)")
            let alarm = Alarm.every(id, .minutes(5)).starting(at: Self.t0).occurrences(24).titled("Alarm \(i)").subtitled("periodic")
            let occurrences = (1 ... 24).map { k in
                Build.occurrence(Self.t0.addingTimeInterval(Double(k) * 300 + Double(i)), k, ["ztron.\(id).\(k).0"])
            }
            return Build.scheduled(alarm, rung: .notification, occurrences: occurrences)
        }
        let registry = Registry(alarms: alarms)
        #expect(registry.alarms.count == 100 && registry.alarms.allSatisfy { $0.occurrences.count == 24 })
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            let save = try Measure.median { _ in try Measure.milliseconds { try store.save(registry) } }
            budget("T-PRF-5 registry save (100 × 24)", median: save, limit: 20)
            let load = Measure.median { _ -> Double in
                var loaded: (registry: Registry, failure: AlarmError?) = (Registry(), nil)
                let elapsed = Measure.milliseconds { loaded = store.load() }
                #expect(loaded.failure == nil && loaded.registry == registry)
                return elapsed
            }
            budget("T-PRF-5 registry load (100 × 24)", median: load, limit: 20)
        }
    }

    /// T-PRF-7 (R-03, R-23): 10 000 `.clock` next-date computations over varying times of day and instants. The budget
    /// is the §11 200 ms loosened ×2 (Appendix C-29): one `Calendar.nextDate` per computation costs about 21 µs on the
    /// host (214 ms per 10 000 in release, 221 ms in debug), and §4.3 mandates that call.
    @Test func tenThousandClockNextDatesWithin400ms() {
        let calendar = Fixtures.rome
        let median = Measure.median { run -> Double in
            var checksum = 0.0
            let elapsed = Measure.milliseconds {
                for i in 0 ..< 10_000 {
                    let now = Self.t0.addingTimeInterval(Double(i * 61 + run))
                    let schedule = Schedule.clock(hour: i % 24, minute: (i * 7) % 60, repeatsOn: [])
                    let dates = Occurrences.next(after: now, for: schedule, scheduledAt: now, calendar: calendar, limit: 1)
                    checksum += dates.first?.timeIntervalSince(now) ?? 0
                }
            }
            #expect(checksum > 0)
            return elapsed
        }
        budget("T-PRF-7 10 000 .clock next dates", median: median, limit: 400)
    }
}
