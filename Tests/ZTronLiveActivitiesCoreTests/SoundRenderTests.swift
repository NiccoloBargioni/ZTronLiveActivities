import AVFAudio
import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-SND-2 and T-SND-3 (SPEC R-04, §4.4 rules 1–3, 5): trim and fade, resampling, downmix, PCM clamping, idempotence,
/// plus the T-PRF-4 smoke measurement (asserted in P9, §11).
@Suite struct SoundRenderTests {
    static let limitFrames = Int(29.5 * 44_100)

    @Test func longSourcesAreTrimmedWithAFade() throws {
        try withSandbox { box in
            let url = try box.write("long.wav", seconds: 45)
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(asset.duration == .seconds(45))
            #expect(asset.notificationDuration == .seconds(29.5))
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
            #expect(Int(file.length) == Self.limitFrames)
            let samples = channels[0]
            #expect(samples.count == Self.limitFrames)
            let fadeFrames = 2_205
            let body = samples[(samples.count - 2 * fadeFrames) ..< (samples.count - fadeFrames)]
            #expect(body.map(abs).max() ?? 0 > 0.49)
            let peaks = SoundSandbox.peaks(samples.suffix(fadeFrames), windows: 5)
            #expect(zip(peaks, peaks.dropFirst()).allSatisfy { $0 > $1 }, "fade peaks \(peaks)")
            #expect(peaks[0] < 0.5 && peaks[4] < 0.11)
            #expect(samples.last == 0)
        }
    }

    @Test func shortSourcesKeepEveryFrameUnfaded() throws {
        try withSandbox { box in
            let url = try box.write("short.caf", seconds: 2, sampleRate: 48_000)
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(asset.duration == .seconds(2))
            #expect(asset.notificationDuration == asset.duration)
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(Int(file.length) == 96_000)
            #expect(file.fileFormat.sampleRate == 48_000)
            #expect(channels[0].suffix(2_400).map(abs).max() ?? 0 > 0.49)
        }
    }

    @Test func fastSourcesAreResampledTo48kHz() throws {
        try withSandbox { box in
            let url = try box.write("fast.wav", seconds: 30, sampleRate: 96_000)
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(asset.duration == .seconds(30))
            #expect(asset.notificationDuration == .seconds(29.5))
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(file.fileFormat.sampleRate == 48_000)
            #expect(Int(file.length) == Int(29.5 * 48_000))
            let samples = channels[0]
            #expect(samples[1_000 ..< 5_000].map(abs).max() ?? 0 > 0.49)
            let peaks = SoundSandbox.peaks(samples.suffix(2_400), windows: 5)
            #expect(zip(peaks, peaks.dropFirst()).allSatisfy { $0 > $1 }, "fade peaks \(peaks)")
            #expect(abs(samples.last ?? 1) < 0.001)
        }
    }

    @Test func moreThanTwoChannelsFoldIntoStereo() throws {
        try withSandbox { box in
            let url = try box.write("quad.wav", seconds: 0.5, sampleRate: 8_000, channels: 4, amplitudes: [0.2, 0.4, 0.6, 0.8])
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(file.fileFormat.channelCount == 2)
            #expect(channels.count == 2 && channels[0].count == 4_000)
            #expect(abs((channels[0].map(abs).max() ?? 0) - 0.4) < 0.002)
            #expect(abs((channels[1].map(abs).max() ?? 0) - 0.6) < 0.002)
        }
        let block = SampleBlock(sampleRate: 8_000, frames: 1, channels: [[1], [0.5], [0], [0.25], [0.5]])
        #expect(SoundWriting.downmixed(block).channels == [[0.5], [0.375]])
        let stereo = SampleBlock(sampleRate: 8_000, frames: 1, channels: [[1], [0.5]])
        #expect(SoundWriting.downmixed(stereo).channels == stereo.channels)
    }

    @Test func pcmIsClampedAndWrittenInBothForms() throws {
        try withSandbox { box in
            let track = PCMTrack.stereo(sampleRate: 8_000).appending([3, -3, 0.5, -0.25, .nan, .infinity, -.infinity, 0])
            let asset = try SoundPipeline.prepare(.pcm(track), in: box.store)
            #expect(asset.digest == SoundDigest.hex16(of: track))
            #expect(asset.duration == track.duration && asset.notificationDuration == track.duration)
            #expect(asset.bundledFileName == nil)
            #expect(asset.playbackURL == box.store.playbackURL(for: asset.digest))
            let (playback, full) = try SoundSandbox.readAll(box.store.playbackURL(for: asset.digest))
            #expect(playback.fileFormat.commonFormat == .pcmFormatFloat32 && playback.fileFormat.channelCount == 2)
            #expect(playback.fileFormat.sampleRate == 8_000)
            #expect(full[0] == [1, 0.5, 0, -1] && full[1] == [-1, -0.25, 1, 0])
            let (notification, short) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(notification.fileFormat.commonFormat == .pcmFormatInt16 && notification.fileFormat.channelCount == 2)
            let expectedLeft: [Float] = [1, 0.5, 0, -1], expectedRight: [Float] = [-1, -0.25, 1, 0]
            #expect(zip(short[0], expectedLeft).allSatisfy { abs($0 - $1) < 0.0001 })
            #expect(zip(short[1], expectedRight).allSatisfy { abs($0 - $1) < 0.0001 })
        }
        #expect(SoundWriting.clamped(.nan) == 0 && SoundWriting.clamped(2) == 1 && SoundWriting.clamped(-7) == -1)
        #expect(SoundWriting.clamped(0.25) == 0.25)
    }

    @Test func emptyTrackAndEmptyFileProduceEmptyAssets() throws {
        try withSandbox { box in
            let asset = try SoundPipeline.prepare(.pcm(.mono()), in: box.store)
            #expect(asset.duration == .zero && asset.notificationDuration == .zero)
            let playbackFrames = try SoundSandbox.frameCount(box.store.playbackURL(for: asset.digest))
            let notificationFrames = try SoundSandbox.frameCount(box.store.notificationURL(for: asset.digest))
            #expect(playbackFrames == 0 && notificationFrames == 0)
            let url = try box.write("empty.caf", seconds: 0, sampleRate: 8_000)
            let fileAsset = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(fileAsset.duration == .zero)
            let emptyFrames = try SoundSandbox.frameCount(box.store.notificationURL(for: fileAsset.digest))
            #expect(emptyFrames == 0)
        }
    }

    @Test func longTracksAreTrimmedLikeFiles() throws {
        try withSandbox { box in
            let track = PCMTrack.mono(sampleRate: 8_000).appendingSine(frequency: 440, duration: .seconds(31))
            let asset = try SoundPipeline.prepare(.pcm(track), in: box.store)
            #expect(asset.duration == .seconds(31) && asset.notificationDuration == .seconds(29.5))
            let (_, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(channels[0].count == Int(29.5 * 8_000))
            let peaks = SoundSandbox.peaks(channels[0].suffix(400), windows: 4)
            #expect(zip(peaks, peaks.dropFirst()).allSatisfy { $0 > $1 }, "fade peaks \(peaks)")
            let fullFrames = try SoundSandbox.frameCount(box.store.playbackURL(for: asset.digest))
            #expect(fullFrames == 31 * 8_000)
        }
    }

    /// T-SND-3: a second `prepare` of the same source returns the same asset and writes nothing.
    @Test func preparingTwiceWritesNothing() throws {
        try withSandbox { box in
            let url = try box.write("once.wav", seconds: 0.5, sampleRate: 8_000)
            let first = try SoundPipeline.prepare(.file(url), in: box.store)
            try SoundSandbox.pin(box.store.notificationURL(for: first.digest))
            let again = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(again == first)
            let stillPinned = try SoundSandbox.isPinned(box.store.notificationURL(for: first.digest))
            #expect(stillPinned)

            let track = PCMTrack.mono(sampleRate: 8_000).appendingSine(frequency: 300, duration: .seconds(0.5))
            let pcm = try SoundPipeline.prepare(.pcm(track), in: box.store)
            try SoundSandbox.pin(box.store.notificationURL(for: pcm.digest))
            try SoundSandbox.pin(box.store.playbackURL(for: pcm.digest))
            let pcmAgain = try SoundPipeline.prepare(.pcm(track), in: box.store)
            #expect(pcmAgain == pcm)
            let notificationPinned = try SoundSandbox.isPinned(box.store.notificationURL(for: pcm.digest))
            let playbackPinned = try SoundSandbox.isPinned(box.store.playbackURL(for: pcm.digest))
            #expect(notificationPinned && playbackPinned)

            // Each variant is rebuilt only when its own file is missing.
            try FileManager.default.removeItem(at: box.store.notificationURL(for: pcm.digest))
            let rebuiltNotification = try SoundPipeline.prepare(.pcm(track), in: box.store)
            #expect(rebuiltNotification == pcm)
            let rebuiltFrames = try SoundSandbox.frameCount(box.store.notificationURL(for: pcm.digest))
            #expect(rebuiltFrames == 4_000)
            let playbackStillPinned = try SoundSandbox.isPinned(box.store.playbackURL(for: pcm.digest))
            #expect(playbackStillPinned)
            try FileManager.default.removeItem(at: box.store.playbackURL(for: pcm.digest))
            let rebuiltPlayback = try SoundPipeline.prepare(.pcm(track), in: box.store)
            #expect(rebuiltPlayback == pcm)
            let playbackFrames = try SoundSandbox.frameCount(box.store.playbackURL(for: pcm.digest))
            #expect(playbackFrames == 4_000)
            #expect(!FileManager.default.fileExists(atPath: box.store.playbackURL(for: pcm.digest).appendingPathExtension("tmp").path))
        }
    }

    @Test func writeFailuresAreBackendErrors() throws {
        try withSandbox { box in
            let blocked = SoundStore(storageURL: try box.write("file.caf", seconds: 0.1, sampleRate: 8_000))
            let description = expectBackend { try SoundPipeline.prepare(.pcm(.mono()), in: blocked) }
            #expect(description?.hasPrefix("creating the sound folders: ") == true)
            try box.store.ensureDirectories()
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: box.store.notificationDirectory.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: box.store.notificationDirectory.path) }
            let url = try box.write("tone.wav", seconds: 0.1, sampleRate: 8_000)
            let locked = expectBackend { try SoundPipeline.prepare(.file(url), in: box.store) }
            #expect(locked?.hasPrefix("writing ztron-") == true)
        }
    }

    /// T-PRF-4 smoke (SPEC §11): 30 s stereo render + write, printed here and asserted in P9.
    @Test func performanceSmokeThirtySecondStereo() throws {
        try withSandbox { box in
            // `Date` timing: `ContinuousClock.measure` is iOS 16+, and the package scheme builds this target at the 15 floor.
            func measure(_ body: () throws -> Void) rethrows -> TimeInterval {
                let start = Date()
                try body()
                return Date().timeIntervalSince(start)
            }
            var track = PCMTrack.stereo()
            let render = measure { track = track.appendingSine(frequency: 440, duration: .seconds(30)) }
            var asset = SoundAsset.system
            let write = try measure { asset = try SoundPipeline.prepare(.pcm(track), in: box.store) }
            let cached = try measure { _ = try SoundPipeline.prepare(.pcm(track), in: box.store) }
            print("T-PRF-4 smoke: render \(render) s, prepare (digest + 2 CAF writes) \(write) s, cached \(cached) s; budget 300 ms in release, asserted in P9")
            #expect(asset.duration == .seconds(30))
            let written = try SoundSandbox.frameCount(box.store.notificationURL(for: asset.digest))
            #expect(written == Int(29.5 * 44_100))
        }
    }
}
