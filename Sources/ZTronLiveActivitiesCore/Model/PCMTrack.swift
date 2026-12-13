import Foundation

/// Interleaved PCM audio built in code (SPEC §4.2); `AlarmSound.pcm` renders it to a file at scheduling time (§4.4).
public struct PCMTrack: Hashable, Sendable {
    /// The sample-rate clamp applied at construction.
    package static let sampleRateRange: ClosedRange<Double> = 8_000 ... 48_000

    /// Frames per second, 8 000 … 48 000.
    public let sampleRate: Double
    /// 1 or 2.
    public let channels: Int
    /// Interleaved samples, nominally −1 … 1 (clamped when written).
    public let samples: [Float]

    init(sampleRate: Double, channels: Int, samples: [Float]) {
        let rate = sampleRate.isFinite ? sampleRate : 44_100
        self.sampleRate = min(max(rate, Self.sampleRateRange.lowerBound), Self.sampleRateRange.upperBound)
        self.channels = (1 ... 2).contains(channels) ? channels : 1
        let whole = samples.count - samples.count % self.channels
        self.samples = whole == samples.count ? samples : Array(samples.prefix(whole))
    }

    /// The length of the track.
    public var duration: Span {
        .seconds(Double(samples.count / channels) / sampleRate)
    }

    /// An empty mono track.
    public static func mono(sampleRate: Double = 44_100) -> PCMTrack {
        PCMTrack(sampleRate: sampleRate, channels: 1, samples: [])
    }

    /// An empty stereo track.
    public static func stereo(sampleRate: Double = 44_100) -> PCMTrack {
        PCMTrack(sampleRate: sampleRate, channels: 2, samples: [])
    }

    /// Appends interleaved samples (a trailing partial frame is dropped, I-1).
    public func appending(_ samples: [Float]) -> PCMTrack {
        PCMTrack(sampleRate: sampleRate, channels: channels, samples: self.samples + samples)
    }

    /// Appends a sine tone on every channel; a non-finite frequency or a duration shorter than one frame is a no-op.
    public func appendingSine(frequency: Double, duration: Span, amplitude: Float = 0.5) -> PCMTrack {
        guard let frames = frames(in: duration), frequency.isFinite else { return self }
        var rendered: [Float] = []
        rendered.reserveCapacity(frames * channels)
        let step = 2 * Double.pi * frequency / sampleRate
        for frame in 0 ..< frames {
            let value = amplitude * Float(sin(step * Double(frame)))
            for _ in 0 ..< channels { rendered.append(value) }
        }
        return appending(rendered)
    }

    /// Appends silence; a duration shorter than one frame is a no-op.
    public func appendingSilence(_ duration: Span) -> PCMTrack {
        guard let frames = frames(in: duration) else { return self }
        return appending([Float](repeating: 0, count: frames * channels))
    }

    /// The track repeated `times` times in a row; below 2, or a count whose sample total would not fit an `Int`,
    /// leaves it unchanged.
    public func repeated(_ times: Int) -> PCMTrack {
        guard times > 1, !samples.isEmpty else { return self }
        let (capacity, overflow) = samples.count.multipliedReportingOverflow(by: times)
        guard !overflow else { return self }
        var all: [Float] = []
        all.reserveCapacity(capacity)
        for _ in 0 ..< times { all.append(contentsOf: samples) }
        return PCMTrack(sampleRate: sampleRate, channels: channels, samples: all)
    }

    /// Whole frames in `duration` at this sample rate, or `nil` when there is none or the count does not fit an `Int`.
    private func frames(in duration: Span) -> Int? {
        let count = (duration.seconds * sampleRate).rounded(.down)
        guard count > 0, let frames = Int(exactly: count) else { return nil }
        return frames
    }
}
