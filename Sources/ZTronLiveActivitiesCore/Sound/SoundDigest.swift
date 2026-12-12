import CryptoKit
import Foundation

/// Content digests for sound assets (SPEC §4.4 rule 5): the same source always maps to the same file name.
package enum SoundDigest {
    /// The first 8 bytes of SHA-256 over `data`, as 16 lowercase hex characters.
    package static func hex16(of data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The digest of a PCM track: its sample rate, channel count and samples, little-endian.
    package static func hex16(of track: PCMTrack) -> String {
        var data = Data()
        withUnsafeBytes(of: track.sampleRate.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(track.channels).littleEndian) { data.append(contentsOf: $0) }
        track.samples.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        return hex16(of: data)
    }
}
