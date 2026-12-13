#if os(iOS)
import AVFAudio
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// Rung E's session rules (SPEC §6.4, §7.4) beyond T-SYS-4/6: the interruption payloads, an interruption pausing and
/// resuming the ring and the keep-alive loop, an alarm-grade ring over the loop handing the session back to
/// `.mixWithOthers` when it stops, and a playback file that is not audio (`soundUnreadable`, §4.4 rule 3).
@Suite(.serialized) struct RingerSessionTests {
    static func note(_ userInfo: [AnyHashable: Any]?) -> Notification {
        Notification(name: AVAudioSession.interruptionNotification, object: nil, userInfo: userInfo)
    }

    static var began: [AnyHashable: Any] { [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue] }

    static func ended(resume: Bool) -> [AnyHashable: Any] {
        [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
         AVAudioSessionInterruptionOptionKey: resume ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : UInt(0)]
    }

    @Test func interruptionPayloads() {
        #expect(AudioSessionLease.interruption(of: Self.note(Self.began)) == .began)
        #expect(AudioSessionLease.interruption(of: Self.note(Self.ended(resume: true))) == .ended(shouldResume: true))
        #expect(AudioSessionLease.interruption(of: Self.note(Self.ended(resume: false))) == .ended(shouldResume: false))
        let endedWithoutOptions = [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue]
        #expect(AudioSessionLease.interruption(of: Self.note(endedWithoutOptions)) == .ended(shouldResume: false))
        #expect(AudioSessionLease.interruption(of: Self.note(nil)) == nil)
        #expect(AudioSessionLease.interruption(of: Self.note([AVAudioSessionInterruptionTypeKey: UInt(99)])) == nil)
        #expect(AudioSessionLease.interruption(of: Self.note([AVAudioSessionInterruptionTypeKey: "began"])) == nil)
    }

    @Test func aPlaybackFileThatIsNotAudioIsSoundUnreadable() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-not-audio-\(UUID().uuidString).caf")
        try Data("not audio".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let asset = SoundAsset(digest: "notaudio", notificationFileName: nil, playbackURL: file, duration: .seconds(1),
                               notificationDuration: .seconds(1), bundledFileName: nil)
        let ringer = AudioRinger()
        let error = await #expect(throws: AlarmError.self) { try await ringer.ring(asset, loop: false, ducking: false) }
        guard case .soundUnreadable(let message)? = error else {
            Issue.record("expected .soundUnreadable, got \(String(describing: error))")
            return
        }
        #expect(message.contains(file.lastPathComponent))
        #expect(await ringer.isRinging == false)
        #expect(await ringer.holdsAudioSession == false)
    }

    /// The observer is a task that subscribes once the ringer first plays, so each posted interruption is repeated
    /// until its effect shows (pausing or resuming twice is harmless).
    @Test(.enabled(if: TestHostEnvironment.isHosted, "the ringer needs the test host's audio session"))
    func interruptionsPauseAndResumeTheRingAndTheLoop() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-ringer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let track = PCMTrack.mono().appendingSine(frequency: 440, duration: .seconds(2))
        let asset = try SoundPipeline.prepare(.pcm(track), in: SoundStore(storageURL: root))
        let ringer = AudioRinger(keepAliveAllowed: true)
        await ringer.keepAlive(true)
        #expect(await ringer.isKeepingAlive)
        try await ringer.ring(asset, loop: true, ducking: true)
        #expect(await ringer.isRinging)
        #expect(AVAudioSession.sharedInstance().categoryOptions.contains(.duckOthers), "an alarm-grade ring ducks others")

        #expect(await settle {
            NotificationCenter.default.post(Self.note(Self.began))
            let ringing = await ringer.isRinging
            let looping = await ringer.isKeepingAlive
            return !ringing && !looping
        }, "`.began` pauses both voices")
        #expect(await ringer.holdsAudioSession, "an interrupted ring keeps its players")
        NotificationCenter.default.post(Self.note(Self.ended(resume: false)))
        #expect(await settle(seconds: 1) { await ringer.isRinging } == false, "`.ended` without `.shouldResume` resumes nothing")
        #expect(await settle {
            NotificationCenter.default.post(Self.note(Self.ended(resume: true)))
            let ringing = await ringer.isRinging
            let looping = await ringer.isKeepingAlive
            return ringing && looping
        }, "`.ended` with `.shouldResume` resumes both")

        // The alarm-grade ring stops while the loop plays: the loop keeps the session, back to `.mixWithOthers`.
        await ringer.stop()
        #expect(await ringer.isRinging == false)
        #expect(await ringer.isKeepingAlive)
        let options = AVAudioSession.sharedInstance().categoryOptions
        #expect(options.contains(.mixWithOthers) && !options.contains(.duckOthers), "the loop's session mixes again")
        await ringer.keepAlive(false)
        #expect(await ringer.holdsAudioSession == false)
    }
}
#endif
