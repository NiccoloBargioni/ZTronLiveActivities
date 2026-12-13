#if os(iOS)
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-SYS-3 (R-04): the notification variant of a `.pcm` sound is named by the request and exists in `Library/Sounds`;
/// the ringer plays the full-length variant. Needs the grant: without rung D no request exists.
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SystemSoundTests {
    @Test func pcmSoundNamesItsNotificationFileAndRings() async throws {
        try await withSystemHarness { h in
            let id: AlarmID = "sine"
            let track = PCMTrack.mono().appendingSine(frequency: 440, duration: .seconds(3))
            let ticket = try await h.schedule(.countdown(id, .minutes(5)).sound(.pcm(track)).ringsUntilStopped())
            guard case .prepared(let asset) = ticket.alarm.sound else {
                Issue.record("a pcm sound is reported as prepared, got \(ticket.alarm.sound)")
                return
            }
            let fileName = try #require(asset.notificationFileName)
            #expect(fileName == "ztron-\(asset.digest).caf" && asset.digest.count == 16)
            let sounds = h.root.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("Sounds", isDirectory: true)
            #expect(FileManager.default.fileExists(atPath: sounds.appendingPathComponent(fileName).path))
            let playback = try #require(asset.playbackURL)
            #expect(FileManager.default.fileExists(atPath: playback.path) && asset.duration == .seconds(3))

            let request = try #require(await h.pending().first { $0.identifier == "ztron.sine.1.0" })
            let sound = try #require(request.content.sound)
            // `UNNotificationSound` exposes no name; its secure-coding archive carries the tone file name.
            let archive = try NSKeyedArchiver.archivedData(withRootObject: sound, requiringSecureCoding: true)
            #expect(String(decoding: archive, as: UTF8.self).contains(fileName))
            #expect(request.content.sound == UNNotificationSound(named: UNNotificationSoundName(fileName)))

            #expect(await h.services.ringer.isRinging == false)
            try await h.services.ringer.ring(asset, loop: true, ducking: true)
            #expect(await h.services.ringer.isRinging)
            await h.services.ringer.stop()
            #expect(await h.services.ringer.isRinging == false)
            // The bundled chime stands in for `.system`.
            try await h.services.ringer.ring(.system, loop: false, ducking: false)
            #expect(await h.services.ringer.isRinging)
            await h.services.ringer.stop()
            #expect(await h.services.ringer.isRinging == false)
        }
    }
}

/// T-SYS-6 (R-12): the Silent Mode probe answers `.unknown` on the simulator and `probeAudibility()` emits exactly once.
@Suite(.serialized, .enabled(if: TestHostEnvironment.isHosted))
struct SystemAudibilityTests {
    @Test func probeIsUnknownOnTheSimulatorAndEmitsOncePerCall() async throws {
        try await withSystemHarness { h in
            var stream = await h.engine.audibility().makeAsyncIterator()
            let first = await h.engine.probeAudibility()
            #expect(first.silentMode == .unknown && first.notificationsAreAudible)
            #expect(await stream.next() == first)
            let second = await h.engine.probeAudibility()
            #expect(second.probedAt > first.probedAt)
            #expect(await stream.next() == second)
            #expect(await SilentModeProbe().probe() == .unknown)
        }
    }
}
#endif
