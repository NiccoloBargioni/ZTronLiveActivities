import AVFAudio
import Foundation

/// Decodes, renders, trims and writes sounds (SPEC §4.4). AVFAudio only, so the host loop can run it.
package enum SoundPipeline {
    /// The longest notification variant (§4.4 rule 2).
    package static let notificationLimit: Span = .seconds(29.5)
    /// The fade applied at a cut (§4.4 rule 2).
    package static let fade: Span = .seconds(0.05)

    /// Prepares `sound` in `store` and returns its asset; the same source yields the same digest and no new file.
    package static func prepare(_ sound: AlarmSound, in store: SoundStore) throws -> SoundAsset {
        // P2 implements decoding, PCM rendering, trimming, CAF writing and idempotence; the P0 shell handles the
        // sources that need no file work.
        switch sound {
        case .system:
            return .system
        case .prepared(let asset):
            return asset
        case .bundled(let name):
            throw AlarmError.soundUnreadable("bundled \(name): the sound pipeline arrives at P2")
        case .file(let url):
            throw AlarmError.soundUnreadable("\(url.lastPathComponent): the sound pipeline arrives at P2")
        case .pcm:
            throw AlarmError.soundUnreadable("pcm: the sound pipeline arrives at P2")
        }
    }
}
