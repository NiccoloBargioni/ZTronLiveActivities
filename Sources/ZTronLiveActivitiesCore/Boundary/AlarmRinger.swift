import Foundation

/// Rung E: in-process playback (SPEC §5.4, §7.4).
public protocol AlarmRinger: Sendable {
    /// Starts playback and returns once it has started.
    /// `loop` repeats the track until `stop()`; `ducking` lowers other audio instead of mixing with it (§6.4).
    func ring(_ asset: SoundAsset, loop: Bool, ducking: Bool) async throws
    /// Silent within 20 ms (T-PRF-2).
    func stop() async
    /// Whether a ring started by `ring` is playing now; the keep-alive loop does not count. The Silent Mode probe
    /// needs an idle ringer (§7.5).
    var isRinging: Bool { get async }
    /// The silent keep-alive loop (§6.4); a no-op when the host lacks the audio background mode.
    func keepAlive(_ on: Bool) async
}
