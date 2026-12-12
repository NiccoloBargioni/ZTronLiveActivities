import AVFAudio
import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-SND-1 (SPEC R-04, §4.4 rules 1, 3, 7): every container decodes to a 16-bit CAF, sources that are not audio are
/// `soundUnreadable`, `.bundled` resolves in a bundle, `.prepared` round-trips once its files exist.
@Suite struct SoundDecodeTests {
    struct Fixture: CustomTestStringConvertible {
        let ext: String, seconds: Double, sampleRate: Double, channels: Int
        var testDescription: String { "\(seconds) s \(ext) \(Int(sampleRate)) Hz × \(channels)" }
    }

    static let fixtures = [
        Fixture(ext: "wav", seconds: 45, sampleRate: 44_100, channels: 1),
        Fixture(ext: "aiff", seconds: 10, sampleRate: 22_050, channels: 2),
        Fixture(ext: "caf", seconds: 2, sampleRate: 48_000, channels: 1),
        Fixture(ext: "m4a", seconds: 5, sampleRate: 44_100, channels: 1),
    ]

    @Test(arguments: fixtures)
    func decodesEveryContainer(fixture: Fixture) throws {
        try withSandbox { box in
            let url = try box.write("tone.\(fixture.ext)", seconds: fixture.seconds, sampleRate: fixture.sampleRate,
                                    channels: fixture.channels)
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            #expect(abs(asset.duration.seconds - fixture.seconds) < 0.001)
            #expect(asset.notificationDuration == min(asset.duration, .seconds(29.5)))
            let bytes = try Data(contentsOf: url)
            #expect(asset.digest == SoundDigest.hex16(of: bytes))
            #expect(asset.notificationFileName == "ztron-\(asset.digest).caf")
            #expect(asset.playbackURL == url)
            #expect(asset.bundledFileName == nil)
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
            #expect(file.fileFormat.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsBigEndian == 0)
            #expect(file.fileFormat.isInterleaved)
            #expect(file.fileFormat.sampleRate == fixture.sampleRate)
            #expect(Int(file.fileFormat.channelCount) == fixture.channels)
            #expect(channels.count == fixture.channels)
            #expect(channels[0].count == Int(min(fixture.seconds, 29.5) * fixture.sampleRate))
            #expect(channels[0].prefix(4_000).map(abs).max() ?? 0 > 0.49)
        }
    }

    /// CoreAudio decodes MP3 but ships no encoder, so the fixture is a real MP3 the environment names (Appendix C-6).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZTRON_MP3_FIXTURE"] != nil))
    func decodesMP3FromEnvironment() throws {
        let path = try #require(ProcessInfo.processInfo.environment["ZTRON_MP3_FIXTURE"])
        try withSandbox { box in
            let url = URL(fileURLWithPath: path)
            let asset = try SoundPipeline.prepare(.file(url), in: box.store)
            let (file, channels) = try SoundSandbox.readAll(box.store.notificationURL(for: asset.digest))
            let expectedFrames = Int(asset.notificationDuration.seconds * file.fileFormat.sampleRate)
            print("T-SND-1 mp3: \(url.lastPathComponent) \(asset.duration.seconds) s, \(file.fileFormat.sampleRate) Hz × "
                  + "\(file.fileFormat.channelCount), notification \(asset.notificationDuration.seconds) s, "
                  + "\(channels[0].count) frames written (\(expectedFrames) expected from the header)")
            #expect(asset.duration.seconds > 1)
            #expect(asset.notificationDuration == min(asset.duration, .seconds(29.5)))
            #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
            #expect(file.fileFormat.sampleRate <= 48_000)
            #expect(abs(channels[0].count - expectedFrames) <= Int(file.fileFormat.sampleRate))
            #expect(channels[0].map(abs).max() ?? 0 > 0.01)
            #expect(asset.playbackURL == url)
        }
    }

    @Test func bundledSoundsResolveInTheBundle() throws {
        try withSandbox { box in
            try box.write("chime.wav", seconds: 1, sampleRate: 8_000)
            try box.write("chime.m4a", seconds: 1, sampleRate: 8_000)
            let wav = try SoundPipeline.prepare(.bundled("chime.wav"), in: box.store, bundle: box.bundle)
            #expect(wav.bundledFileName == "chime.wav")
            #expect(wav.playbackURL == box.resources.appendingPathComponent("chime.wav"))
            let wavBytes = try Data(contentsOf: box.resources.appendingPathComponent("chime.wav"))
            #expect(wav.digest == SoundDigest.hex16(of: wavBytes))
            #expect(box.store.exists(box.store.notificationURL(for: wav.digest)))
            let m4a = try SoundPipeline.prepare(.bundled("chime.m4a"), in: box.store, bundle: box.bundle)
            #expect(m4a.bundledFileName == nil)
            #expect(m4a.digest != wav.digest)
            // The same bytes as `.file` share the digest and the notification file; only the rung A2 name differs.
            let asFile = try SoundPipeline.prepare(.file(box.resources.appendingPathComponent("chime.wav")), in: box.store)
            #expect(asFile.digest == wav.digest && asFile.bundledFileName == nil)
            let description = expectUnreadable { try SoundPipeline.prepare(.bundled("missing.wav"), in: box.store, bundle: box.bundle) }
            #expect(description?.contains("missing.wav") == true)
        }
    }

    @Test func rungA2NamesNeedALinearContainer() {
        #expect(SoundPipeline.rungA2FileName("a.caf") == "a.caf")
        #expect(SoundPipeline.rungA2FileName("a.WAV") == "a.WAV")
        #expect(SoundPipeline.rungA2FileName("a.aif") == "a.aif")
        #expect(SoundPipeline.rungA2FileName("Sounds/a.aiff") == "Sounds/a.aiff")
        #expect(SoundPipeline.rungA2FileName("a.mp3") == nil)
        #expect(SoundPipeline.rungA2FileName("a.m4a") == nil)
        #expect(SoundPipeline.rungA2FileName("noext") == nil)
    }

    @Test func unreadableSourcesAreReported() throws {
        try withSandbox { box in
            let missing = box.resources.appendingPathComponent("nothing.wav")
            #expect(expectUnreadable { try SoundPipeline.prepare(.file(missing), in: box.store) }?.hasPrefix("nothing.wav") == true)
            let junk = try box.writeJunk("junk.mp3")
            #expect(expectUnreadable { try SoundPipeline.prepare(.file(junk), in: box.store) }?.hasPrefix("junk.mp3") == true)
            expectUnreadable { try SoundPipeline.prepare(.bundled("junk.mp3"), in: box.store, bundle: box.bundle) }
            #expect(!box.store.exists(box.store.notificationDirectory))
        }
    }

    @Test func systemAndPreparedPassThrough() throws {
        try withSandbox { box in
            let system = try SoundPipeline.prepare(.system, in: box.store)
            let preparedSystem = try SoundPipeline.prepare(.prepared(.system), in: box.store)
            #expect(system == .system && preparedSystem == .system)
            let track = PCMTrack.mono(sampleRate: 8_000).appendingSine(frequency: 440, duration: .seconds(0.2))
            let asset = try SoundPipeline.prepare(.pcm(track), in: box.store)
            let roundTrip = try SoundPipeline.prepare(.prepared(asset), in: box.store)
            #expect(roundTrip == asset)
            let fileAsset = try SoundPipeline.prepare(.file(try box.write("f.caf", seconds: 0.1, sampleRate: 8_000)), in: box.store)
            let fileRoundTrip = try SoundPipeline.prepare(.prepared(fileAsset), in: box.store)
            #expect(fileRoundTrip == fileAsset)

            try FileManager.default.removeItem(at: box.store.playbackURL(for: asset.digest))
            let playbackGone = expectUnreadable { try SoundPipeline.prepare(.prepared(asset), in: box.store) }
            #expect(playbackGone == "prepared \(asset.digest): \(asset.digest).caf is missing")
            try FileManager.default.removeItem(at: box.store.notificationURL(for: fileAsset.digest))
            let notificationGone = expectUnreadable { try SoundPipeline.prepare(.prepared(fileAsset), in: box.store) }
            #expect(notificationGone == "prepared \(fileAsset.digest): ztron-\(fileAsset.digest).caf is missing")
        }
    }

    @Test func failureFunnels() throws {
        let three = try SoundFailure.required(3, "x")
        #expect(three == 3)
        #expect(expectUnreadable { try SoundFailure.required(nil as Int?, "nothing there") } == "nothing there")
        try SoundFailure.rejecting(nil, "ok")
        let rejected = expectUnreadable { try SoundFailure.rejecting(NSError(domain: "t", code: 7), "conv") }
        #expect(rejected?.hasPrefix("conv: ") == true)
        let five = try SoundFailure.unreadable("s") { 5 }
        #expect(five == 5)
        #expect(expectUnreadable { try SoundFailure.unreadable("s") { throw AlarmError.notActivated } }?.hasPrefix("s: ") == true)
        let value = try SoundFailure.backend("op") { "v" }
        #expect(value == "v")
        #expect(expectBackend { try SoundFailure.backend("op") { throw AlarmError.notActivated } }?.hasPrefix("op: ") == true)
        // A block with more than two channels has no standard format: the funnel reports it instead of trapping.
        let quad = SampleBlock(sampleRate: 96_000, frames: 1, channels: [[0], [0], [0], [0]])
        expectUnreadable { try SoundDecoding.resampled(quad, to: 48_000, source: "quad") }
    }
}
