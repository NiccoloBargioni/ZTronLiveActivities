import AVFAudio
import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// A temporary directory per test holding a `SoundStore` container and a resource folder that doubles as a `Bundle`
/// (SPEC §13.2 P2: fixtures are generated, never committed). Fixture tones are sines at `frequency` Hz, amplitude 0.5.
struct SoundSandbox {
    let root: URL
    let store: SoundStore
    let resources: URL
    let bundle: Bundle

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-sound-\(UUID().uuidString)", isDirectory: true)
        resources = root.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        store = SoundStore(storageURL: root.appendingPathComponent("container", isDirectory: true))
        bundle = try #require(Bundle(url: resources))
    }

    func remove() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.notificationDirectory.path)
        try? FileManager.default.removeItem(at: root)
    }

    /// Writes a tone as `name` in the resource folder; the container format follows the extension (wav, aiff, caf, m4a).
    /// `amplitudes` gives one level per channel (0.5 everywhere by default); more than two channels use a quadraphonic layout.
    @discardableResult
    func write(_ name: String, seconds: Double, sampleRate: Double = 44_100, channels: Int = 1, frequency: Double = 440,
               amplitudes: [Float]? = nil) throws -> URL {
        let url = resources.appendingPathComponent(name, isDirectory: false)
        let frames = Int(seconds * sampleRate)
        let format = try #require(Self.format(sampleRate: sampleRate, channels: channels))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(frames, 1))))
        let data = try #require(buffer.floatChannelData)
        let levels = amplitudes ?? [Float](repeating: 0.5, count: channels)
        for channel in 0 ..< channels {
            for frame in 0 ..< frames {
                data[channel][frame] = levels[channel] * Float(sin(2 * Double.pi * frequency * Double(frame) / sampleRate))
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        let ext = url.pathExtension.lowercased()
        let file = try AVAudioFile(forWriting: url, settings: Self.settings(for: ext, sampleRate: sampleRate, channels: channels))
        if frames > 0 { try file.write(from: buffer) }
        return url
    }

    /// Writes bytes no decoder accepts.
    @discardableResult
    func writeJunk(_ name: String) throws -> URL {
        let url = resources.appendingPathComponent(name, isDirectory: false)
        try Data(repeating: 0x5A, count: 4_096).write(to: url)
        return url
    }

    static func format(sampleRate: Double, channels: Int) -> AVAudioFormat? {
        guard channels > 2 else { return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)) }
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Quadraphonic) else { return nil }
        return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
    }

    static func settings(for ext: String, sampleRate: Double, channels: Int) -> [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch ext {
        case "m4a":
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
        case "caf":
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 32
            settings[AVLinearPCMIsFloatKey] = true
            settings[AVLinearPCMIsBigEndianKey] = false
        default:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 16
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = (ext == "aiff" || ext == "aif")
        }
        return settings
    }

    /// Every frame of `url` as float channels, read the way the pipeline reads (a single read may return fewer frames).
    static func readAll(_ url: URL) throws -> (file: AVAudioFile, channels: [[Float]]) {
        let file = try AVAudioFile(forReading: url)
        let block = try SoundDecoding.read(file, frames: Int(file.length), source: url.lastPathComponent)
        return (file, block.channels)
    }

    /// The frame count of the audio file at `url`.
    static func frameCount(_ url: URL) throws -> Int { Int(try AVAudioFile(forReading: url).length) }

    /// The peak absolute sample of each of `windows` equal consecutive windows over `samples`.
    static func peaks(_ samples: ArraySlice<Float>, windows: Int) -> [Float] {
        let width = samples.count / windows
        return (0 ..< windows).map { window in
            let start = samples.startIndex + window * width
            return samples[start ..< start + width].reduce(0) { max($0, abs($1)) }
        }
    }

    /// Replaces the file's content with junk and pins its modification date, so a later write is detectable twice over.
    static let pinnedDate = Date(timeIntervalSinceReferenceDate: 0)

    static func pin(_ url: URL) throws {
        try Data(repeating: 0xA5, count: 64).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: pinnedDate], ofItemAtPath: url.path)
    }

    static func isPinned(_ url: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try Data(contentsOf: url) == Data(repeating: 0xA5, count: 64) && attributes[.modificationDate] as? Date == pinnedDate
    }
}

/// Runs `body` in a fresh sandbox and removes it afterwards, failures included.
func withSandbox(_ body: (SoundSandbox) throws -> Void) throws {
    let sandbox = try SoundSandbox()
    defer { sandbox.remove() }
    try body(sandbox)
}

/// Asserts that `body` throws `AlarmError.soundUnreadable` and returns its description.
@discardableResult
func expectUnreadable<R>(sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> R) -> String? {
    let error = #expect(throws: AlarmError.self, sourceLocation: sourceLocation) { _ = try body() }
    guard case .soundUnreadable(let description)? = error else {
        Issue.record("expected soundUnreadable, got \(String(describing: error))", sourceLocation: sourceLocation)
        return nil
    }
    return description
}

/// Asserts that `body` throws `AlarmError.backend` and returns its description.
@discardableResult
func expectBackend<R>(sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> R) -> String? {
    let error = #expect(throws: AlarmError.self, sourceLocation: sourceLocation) { _ = try body() }
    guard case .backend(let description)? = error else {
        Issue.record("expected backend, got \(String(describing: error))", sourceLocation: sourceLocation)
        return nil
    }
    return description
}
