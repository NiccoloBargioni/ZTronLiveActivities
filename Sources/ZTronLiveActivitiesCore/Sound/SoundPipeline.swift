import AVFAudio
import Foundation

/// Decodes, renders, trims and writes sounds (SPEC §4.4). AVFAudio only, so the host loop can run it.
/// Decoding lives in `SoundDecoding.swift`, shaping and writing in `SoundWriting.swift` (Appendix C-7).
package enum SoundPipeline {
    /// The longest notification variant (§4.4 rule 2).
    package static let notificationLimit: Span = .seconds(29.5)
    /// The fade applied at a cut (§4.4 rule 2).
    package static let fade: Span = .seconds(0.05)
    /// The highest sample rate a notification variant keeps; faster sources are resampled to it (§4.4 rule 2).
    package static let notificationRateLimit: Double = 48_000
    /// The extensions rung A2 can name straight from the bundle (§4.4 rule 7).
    static let rungA2Extensions: Set<String> = ["caf", "wav", "aif", "aiff"]

    /// Prepares `sound` in `store` and returns its asset; the same source yields the same digest and no new file
    /// (rule 5). `.bundled` names are resolved in `bundle`, the app's main bundle unless a test supplies its own.
    package static func prepare(_ sound: AlarmSound, in store: SoundStore, bundle: Bundle = .main) throws -> SoundAsset {
        switch sound {
        case .system:
            return .system
        case .prepared(let asset):
            return try verified(asset, in: store)
        case .bundled(let name):
            let url = try SoundFailure.required(bundle.url(forResource: name, withExtension: nil),
                                                "bundled \(name): no such resource in the bundle")
            return try prepareFile(at: url, bundledFileName: rungA2FileName(name), in: store)
        case .file(let url):
            return try prepareFile(at: url, bundledFileName: nil, in: store)
        case .pcm(let track):
            return try preparePCM(track, in: store)
        }
    }

    /// `name` when its extension is one rung A2 accepts (case-insensitive), otherwise `nil`.
    static func rungA2FileName(_ name: String) -> String? {
        rungA2Extensions.contains(URL(fileURLWithPath: name).pathExtension.lowercased()) ? name : nil
    }

    /// Whole frames in `span` at `rate`.
    static func frames(of span: Span, at rate: Double) -> Int { Int((span.seconds * rate).rounded(.down)) }

    /// Rule 2 over decoded samples: stereo at most, at most 48 kHz, faded over the last 50 ms when `trimmed`,
    /// 16-bit little-endian interleaved.
    static func notificationVariant(_ block: SampleBlock, trimmed: Bool, source: String) throws -> AVAudioPCMBuffer {
        var shaped = SoundWriting.downmixed(block)
        if shaped.sampleRate > notificationRateLimit {
            shaped = try SoundDecoding.resampled(shaped, to: notificationRateLimit, source: source)
        }
        if trimmed { shaped = SoundWriting.fadedOut(shaped, frames: frames(of: fade, at: shaped.sampleRate)) }
        return try SoundWriting.int16Buffer(shaped, source: source)
    }

    /// Rules 1–3 and 5 for `.bundled` and `.file`: the digest covers the source bytes, the playback variant is the
    /// source itself, the notification variant is written once.
    private static func prepareFile(at url: URL, bundledFileName: String?, in store: SoundStore) throws -> SoundAsset {
        let source = url.lastPathComponent
        let bytes = try SoundFailure.unreadable(source) { try Data(contentsOf: url, options: .mappedIfSafe) }
        let file = try SoundDecoding.open(url, source: source)
        let digest = SoundDigest.hex16(of: bytes)
        let rate = file.processingFormat.sampleRate
        let totalFrames = Int(file.length)
        let duration = Span.seconds(Double(totalFrames) / rate)
        let notificationURL = store.notificationURL(for: digest)
        if !store.exists(notificationURL) {
            try store.ensureDirectories()
            let limit = frames(of: notificationLimit, at: rate)
            let block = try SoundDecoding.read(file, frames: min(totalFrames, limit), source: source)
            let variant = try notificationVariant(block, trimmed: totalFrames > limit, source: source)
            try SoundWriting.write(variant, to: notificationURL)
        }
        return SoundAsset(digest: digest, notificationFileName: store.notificationFileName(for: digest), playbackURL: url,
                          duration: duration, notificationDuration: min(duration, notificationLimit),
                          bundledFileName: bundledFileName)
    }

    /// Rules 1–3 and 5 for `.pcm`: the digest covers the track, both variants are written once, each one only when
    /// its own file is missing.
    private static func preparePCM(_ track: PCMTrack, in store: SoundStore) throws -> SoundAsset {
        let digest = SoundDigest.hex16(of: track)
        let source = "pcm \(digest)"
        let playbackURL = store.playbackURL(for: digest)
        let notificationURL = store.notificationURL(for: digest)
        if !store.exists(playbackURL) {
            try store.ensureDirectories()
            let full = try SoundWriting.float32Buffer(interleaved: track.samples, channels: track.channels,
                                                     sampleRate: track.sampleRate, source: source)
            try SoundWriting.write(full, to: playbackURL)
        }
        if !store.exists(notificationURL) {
            try store.ensureDirectories()
            let limit = frames(of: notificationLimit, at: track.sampleRate)
            let totalFrames = track.samples.count / track.channels
            let kept = Array(track.samples.prefix(min(totalFrames, limit) * track.channels))
            let block = SoundWriting.deinterleaved(kept, channels: track.channels, sampleRate: track.sampleRate)
            let variant = try notificationVariant(block, trimmed: totalFrames > limit, source: source)
            try SoundWriting.write(variant, to: notificationURL)
        }
        return SoundAsset(digest: digest, notificationFileName: store.notificationFileName(for: digest), playbackURL: playbackURL,
                          duration: track.duration, notificationDuration: min(track.duration, notificationLimit),
                          bundledFileName: nil)
    }

    /// Rule 3 for `.prepared`: the asset is returned as-is once every file it names is in place.
    private static func verified(_ asset: SoundAsset, in store: SoundStore) throws -> SoundAsset {
        let files = [asset.notificationFileName.map { store.notificationDirectory.appendingPathComponent($0, isDirectory: false) },
                     asset.playbackURL]
        for case let url? in files where !store.exists(url) {
            throw AlarmError.soundUnreadable("prepared \(asset.digest): \(url.lastPathComponent) is missing")
        }
        return asset
    }
}
