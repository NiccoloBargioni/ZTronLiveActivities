import AVFAudio
import Foundation

/// Deinterleaved samples with their sample rate: the pipeline's working form between decode and write.
/// `channels` holds at least one array and every array holds exactly `frames` samples.
struct SampleBlock {
    var sampleRate: Double
    var frames: Int
    var channels: [[Float]]
}

/// Maps every AVFAudio and file-system failure onto the two `AlarmError` cases the pipeline reports (SPEC §4.4 rule 1):
/// a source that cannot be decoded is `soundUnreadable`, a file that cannot be written or removed is `backend`.
enum SoundFailure {
    /// Runs `body`; any error becomes `soundUnreadable` naming `source`.
    static func unreadable<T>(_ source: String, _ body: () throws -> T) throws -> T {
        do { return try body() } catch { throw AlarmError.soundUnreadable("\(source): \(error.localizedDescription)") }
    }

    /// Runs `body`; any error becomes `backend` naming `operation`.
    static func backend<T>(_ operation: String, _ body: () throws -> T) throws -> T {
        do { return try body() } catch { throw AlarmError.backend("\(operation): \(error.localizedDescription)") }
    }

    /// Unwraps a failable AVFAudio or bundle result; `nil` is `soundUnreadable(description)`.
    static func required<T>(_ value: T?, _ description: String) throws -> T {
        guard let value else { throw AlarmError.soundUnreadable(description) }
        return value
    }

    /// Rethrows an error an `AVAudioConverter` reported through its out-parameter as `soundUnreadable`.
    static func rejecting(_ error: NSError?, _ source: String) throws {
        if let error { throw AlarmError.soundUnreadable("\(source): \(error.localizedDescription)") }
    }
}

/// Reads sources through `AVAudioFile` and resamples through `AVAudioConverter` (SPEC §4.4 rules 1–2).
enum SoundDecoding {
    /// Frames per `AVAudioFile.read` call. A read may return fewer frames than asked even before the end of the file,
    /// so reading loops until the frames arrive or a read comes back empty.
    static let chunkFrames = 65_536

    /// Opens `url` for reading; any failure is `soundUnreadable`.
    static func open(_ url: URL, source: String) throws -> AVAudioFile {
        try SoundFailure.unreadable(source) { try AVAudioFile(forReading: url) }
    }

    /// The first `frames` frames of `file` at its own sample rate; a file that ends early yields what it has.
    static func read(_ file: AVAudioFile, frames: Int, source: String) throws -> SampleBlock {
        let format = file.processingFormat
        let chunk = try SoundFailure.required(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunkFrames)), "\(source): no decode buffer")
        let data = try SoundFailure.required(chunk.floatChannelData, "\(source): no float channel data")
        var block = SampleBlock(sampleRate: format.sampleRate, frames: 0,
                                channels: [[Float]](repeating: [], count: Int(format.channelCount)))
        if frames > 0 {
            repeat {
                let wanted = AVAudioFrameCount(min(frames - block.frames, chunkFrames))
                try SoundFailure.unreadable(source) { try file.read(into: chunk, frameCount: wanted) }
                let got = Int(chunk.frameLength)
                for channel in block.channels.indices {
                    block.channels[channel].append(contentsOf: UnsafeBufferPointer(start: data[channel], count: got))
                }
                block.frames += got
            } while chunk.frameLength > 0 && block.frames < frames
        }
        return block
    }

    /// `block` at `rate` Hz through `AVAudioConverter`: the whole input is offered once, then end-of-stream flushes the
    /// converter's tail, so the output holds every frame of the input scaled by the rate ratio.
    static func resampled(_ block: SampleBlock, to rate: Double, source: String) throws -> SampleBlock {
        let input = try buffer(block, source: source)
        let format = try SoundFailure.required(
            AVAudioFormat(standardFormatWithSampleRate: rate, channels: input.format.channelCount), "\(source): no target format")
        let converter = try SoundFailure.required(AVAudioConverter(from: input.format, to: format), "\(source): no converter")
        let capacity = AVAudioFrameCount((Double(block.frames) * rate / block.sampleRate).rounded(.up))
        let output = try SoundFailure.required(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity), "\(source): no resample buffer")
        let feed = SingleInput(input)
        var error: NSError?
        _ = converter.convert(to: output, error: &error) { _, status in feed.next(status) }
        try SoundFailure.rejecting(error, source)
        return try samples(of: output, source: source)
    }

    /// Feeds one buffer to an `AVAudioConverter`, then signals end-of-stream so the converter flushes its tail. The
    /// converter calls its input block synchronously on the converting thread, so the single slot is never shared
    /// across threads; the block's `@Sendable` annotation is what makes this class necessary.
    private final class SingleInput: @unchecked Sendable {
        private var pending: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) { pending = buffer }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            guard let buffer = pending else {
                status.pointee = .endOfStream
                return nil
            }
            pending = nil
            status.pointee = .haveData
            return buffer
        }
    }

    /// A float32 deinterleaved buffer holding `block` (the converter's input form).
    static func buffer(_ block: SampleBlock, source: String) throws -> AVAudioPCMBuffer {
        let format = try SoundFailure.required(
            AVAudioFormat(standardFormatWithSampleRate: block.sampleRate, channels: AVAudioChannelCount(block.channels.count)),
            "\(source): no \(block.channels.count)-channel format")
        let buffer = try SoundFailure.required(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block.frames)), "\(source): no buffer")
        let data = try SoundFailure.required(buffer.floatChannelData, "\(source): no float channel data")
        for (channel, samples) in block.channels.enumerated() {
            _ = UnsafeMutableBufferPointer(start: data[channel], count: block.frames).initialize(fromContentsOf: samples)
        }
        buffer.frameLength = AVAudioFrameCount(block.frames)
        return buffer
    }

    /// The samples of a float32 deinterleaved buffer.
    static func samples(of buffer: AVAudioPCMBuffer, source: String) throws -> SampleBlock {
        let data = try SoundFailure.required(buffer.floatChannelData, "\(source): no float channel data")
        let frames = Int(buffer.frameLength)
        let channels = (0 ..< Int(buffer.format.channelCount)).map { Array(UnsafeBufferPointer(start: data[$0], count: frames)) }
        return SampleBlock(sampleRate: buffer.format.sampleRate, frames: frames, channels: channels)
    }
}
