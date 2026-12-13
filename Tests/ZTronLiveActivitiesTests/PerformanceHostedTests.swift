#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// SPEC §11 simulator budgets (R-26, P9): T-PRF-2, T-PRF-3, T-PRF-6 and the ≤ 1 ms return of `AlarmCenter.cancel`
/// (T-PRF-1), hosted in the test host (real `AudioRinger`, real `UNUserNotificationCenter`, `Bundle.main` sounds).
/// The Release build of the host (scheme `ZTronTestHostPerformance`, `-configuration Release`) asserts them, median of
/// 5 after 1 warm-up; the Debug hosted run prints the medians without asserting (`Measure.asserts`). Outside the host
/// the suite is skipped. Appendix C-29 records the measurements.
@Suite("Performance", .serialized, .enabled(if: TestHostEnvironment.isHosted))
struct PerformanceHostedTests {
    /// The 30 s stereo AAC the test host bundles for T-PRF-3 (`TestHost/App/Resources/testhost-30s.m4a`, made with
    /// `afconvert`; no MP3 encoder exists on the build machine, Appendix C-6).
    static let bundled30s = "testhost-30s.m4a"

    /// T-PRF-1 (R-14): `AlarmCenter.cancel` enqueues on the engine and returns.
    @Test func centerCancelReturnsWithin1ms() async throws {
        try await withSystemHarness { h in
            let center = h.center
            let median = try await Measure.median { run -> Double in
                let id = AlarmID("prf1-center-\(run)")
                _ = try await h.schedule(.countdown(id, .minutes(5 + Double(run))).ringsUntilStopped())
                let elapsed = Measure.milliseconds { center.cancel(id) }
                #expect(await settle { await h.engine.ticket(id) == nil })
                return elapsed
            }
            budget("T-PRF-1 AlarmCenter.cancel returns", median: median, limit: 1)
        }
    }

    /// T-PRF-2 (R-14): `AudioRinger.stop()` on a looping 3 s sine, timed from the call to the moment the player reports
    /// `isPlaying == false` (§11's arrow, §5.4's "≤ 20 ms to silence"): the ringer stamps that moment right after
    /// `player.stop()`, before it releases the session (§7.4). The whole call, the session's release included, is timed
    /// around the call as well and printed beside it.
    @Test func ringerStopSilencesWithin20ms() async throws {
        try await withSystemHarness { h in
            let ringer = h.services.ringer
            let track = PCMTrack.mono().appendingSine(frequency: 440, duration: .seconds(3))
            let asset = try SoundPipeline.prepare(.pcm(track), in: SoundStore(storageURL: h.root))
            var wholeCalls: [Double] = []
            let median = try await Measure.median { run -> Double in
                try await ringer.ring(asset, loop: true, ducking: true)
                #expect(await ringer.isRinging)
                let start = DispatchTime.now().uptimeNanoseconds
                let call = await Measure.milliseconds { await ringer.stop() }
                if run > 0 { wholeCalls.append(call) }
                let silence = try #require(await ringer.lastSilence)
                #expect(silence.stillPlaying == false, "the player reports isPlaying == false once stopped")
                #expect(await ringer.isRinging == false)
                return Double(silence.uptime - start) / 1_000_000
            }
            budget("T-PRF-2 AudioRinger.stop() → AVAudioPlayer.isPlaying == false", median: median, limit: 20)
            print(String(format: "T-PRF-2 the whole stop() call, the session's release included: median %.3f ms",
                         Measure.median(wholeCalls)))
        }
    }

    /// T-PRF-3 (R-04): `schedule` of a `.bundled` 30 s sound into a fresh container (decode + trim + fade + CAF write)
    /// and again with the digest already in place (one `stat`, rule 5). Each run uses a fresh harness, so the first
    /// schedule of every run is a first-time preparation; the pipeline alone is measured beside the whole `schedule`.
    @Test func bundledThirtySecondSoundSchedulesWithin1500msFirstAnd50msCached() async throws {
        var first: [Double] = [], cached: [Double] = [], pipelineFirst: [Double] = [], pipelineCached: [Double] = []
        for run in 0 ..< 6 {
            try await withSystemHarness { h in
                let sound = AlarmSound.bundled(Self.bundled30s)
                let firstTime = try await Measure.milliseconds {
                    let ticket = try await h.schedule(.countdown(AlarmID("prf3-first-\(run)"), .minutes(5)).sound(sound))
                    #expect(ticket.alarm.sound == sound)
                }
                let again = try await Measure.milliseconds {
                    _ = try await h.schedule(.countdown(AlarmID("prf3-cached-\(run)"), .minutes(6)).sound(sound))
                }
                let store = SoundStore(storageURL: h.root.appendingPathComponent("pipeline-only", isDirectory: true))
                var asset = SoundAsset.system
                let pipeline = try Measure.milliseconds { asset = try SoundPipeline.prepare(sound, in: store) }
                #expect(asset.duration.seconds > 29.9 && asset.duration.seconds < 30.1 && asset.notificationDuration == SoundPipeline.notificationLimit)
                let pipelineAgain = try Measure.milliseconds { _ = try SoundPipeline.prepare(sound, in: store) }
                if run > 0 {
                    first.append(firstTime); cached.append(again); pipelineFirst.append(pipeline); pipelineCached.append(pipelineAgain)
                }
            }
        }
        budget("T-PRF-3 schedule(.bundled 30 s m4a), first time", median: Measure.median(first), limit: 1_500)
        budget("T-PRF-3 schedule(.bundled 30 s m4a), cached", median: Measure.median(cached), limit: 50)
        print(String(format: "T-PRF-3 pipeline only: first %.3f ms, cached %.3f ms", Measure.median(pipelineFirst), Measure.median(pipelineCached)))
    }

    /// T-PRF-6 (R-02): `now − fireDate` when `.fired` arrives for a 3 s chime countdown with the app foreground; the fire
    /// loop sleeps through `SystemTimeSource` and the event crosses the engine's stream.
    @Test func inProcessFireLatencyWithin100ms() async throws {
        try await withSystemHarness { h in
            let median = try await Measure.median { run -> Double in
                let id = AlarmID("prf6-\(run)")
                var events = await h.engine.events(of: id).makeAsyncIterator()
                _ = try await h.schedule(.countdown(id, .seconds(3)).titled("T-PRF-6"))
                var latency = Double.nan
                while let event = await events.next() {
                    if case .fired(_, let at) = event {
                        latency = Date().timeIntervalSince(at) * 1_000
                        break
                    }
                }
                #expect(latency.isFinite, "a `.fired` arrives for \(id)")
                await h.engine.cancel(id)
                return latency
            }
            budget("T-PRF-6 in-process fire latency (3 s countdown, foreground)", median: median, limit: 100)
        }
    }
}
#endif
