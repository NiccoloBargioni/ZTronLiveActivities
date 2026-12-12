import AVFAudio
import Foundation

/// Shapes the notification variant and writes CAF files (SPEC §4.4 rules 1–3).
enum SoundWriting {
    /// Rule 1: a sample clamped to −1 … 1; NaN counts as silence.
    static func clamped(_ sample: Float) -> Float {
        if sample.isNaN { return 0 }
        return min(max(sample, -1), 1)
    }

    /// Interleaved samples split into one array per channel.
    static func deinterleaved(_ samples: [Float], channels count: Int, sampleRate: Double) -> SampleBlock {
        let frames = samples.count / count
        var channels = [[Float]](repeating: [], count: count)
        for channel in 0 ..< count {
            channels[channel].reserveCapacity(frames)
            for frame in 0 ..< frames { channels[channel].append(samples[frame * count + channel]) }
        }
        return SampleBlock(sampleRate: sampleRate, frames: frames, channels: channels)
    }

    /// Rule 2 keeps the source channel count for mono and stereo. More channels fold into a stereo pair: even-indexed
    /// channels average into the left, odd-indexed channels into the right (L C Ls / R LFE Rs for a 5.1 layout).
    static func downmixed(_ block: SampleBlock) -> SampleBlock {
        guard block.channels.count > 2 else { return block }
        var pair = [[Float]](repeating: [Float](repeating: 0, count: block.frames), count: 2)
        let evens = (block.channels.count + 1) / 2, odds = block.channels.count / 2
        let weights: [Float] = [1 / Float(evens), 1 / Float(odds)]
        for (index, channel) in block.channels.enumerated() {
            let side = index % 2
            for frame in 0 ..< block.frames { pair[side][frame] += channel[frame] * weights[side] }
        }
        return SampleBlock(sampleRate: block.sampleRate, frames: block.frames, channels: pair)
    }

    /// Rule 2's fade: the last `fadeFrames` frames scaled linearly from full level down to zero at the final frame.
    static func fadedOut(_ block: SampleBlock, frames fadeFrames: Int) -> SampleBlock {
        var faded = block
        let span = min(fadeFrames, block.frames)
        for index in 0 ..< span {
            let gain = Float(span - 1 - index) / Float(span)
            let frame = block.frames - span + index
            for channel in faded.channels.indices { faded.channels[channel][frame] *= gain }
        }
        return faded
    }

    /// Rule 2's on-disk form: Linear PCM 16-bit little-endian, interleaved, at the block's rate.
    static func int16Buffer(_ block: SampleBlock, source: String) throws -> AVAudioPCMBuffer {
        let count = block.channels.count
        let format = try SoundFailure.required(
            AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: block.sampleRate, channels: AVAudioChannelCount(count),
                          interleaved: true),
            "\(source): no 16-bit format")
        let buffer = try SoundFailure.required(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block.frames)), "\(source): no 16-bit buffer")
        let data = try SoundFailure.required(buffer.int16ChannelData, "\(source): no 16-bit channel data")
        for frame in 0 ..< block.frames {
            for channel in 0 ..< count {
                data[0][frame * count + channel] = Int16((clamped(block.channels[channel][frame]) * 32_767).rounded())
            }
        }
        buffer.frameLength = AVAudioFrameCount(block.frames)
        return buffer
    }

    /// Rule 3's playback form for `.pcm`: Linear PCM float32, interleaved, samples clamped.
    static func float32Buffer(interleaved samples: [Float], channels count: Int, sampleRate: Double,
                              source: String) throws -> AVAudioPCMBuffer {
        let frames = samples.count / count
        let format = try SoundFailure.required(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(count),
                          interleaved: true),
            "\(source): no float32 format")
        let buffer = try SoundFailure.required(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)), "\(source): no float32 buffer")
        let data = try SoundFailure.required(buffer.floatChannelData, "\(source): no float channel data")
        for index in 0 ..< frames * count { data[0][index] = clamped(samples[index]) }
        buffer.frameLength = AVAudioFrameCount(frames)
        return buffer
    }

    /// Writes `buffer` as a CAF at `url` through a temporary sibling, so a crash mid-write never leaves a partial file
    /// under a name rule 5 would trust. Any failure is `AlarmError.backend`.
    static func write(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let temporary = url.appendingPathExtension("tmp")
        try SoundFailure.backend("writing \(url.lastPathComponent)") {
            try writeFile(buffer, to: temporary)
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    /// The file's processing format is the buffer's own, so no conversion happens; `AVAudioFile` finalises the file when
    /// it is released, which is why the write lives in its own function.
    private static func writeFile(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: buffer.format.settings, commonFormat: buffer.format.commonFormat,
                                   interleaved: buffer.format.isInterleaved)
        try file.write(from: buffer)
    }
}
