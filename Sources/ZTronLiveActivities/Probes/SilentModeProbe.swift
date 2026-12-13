#if os(iOS)
import AudioToolbox
import Foundation
import ZTronLiveActivitiesCore

/// The Silent Mode probe (SPEC §7.5, F-16, Appendix E-1): the wall time a 0.5 s silent system sound takes to complete.
/// A muted ringer completes the sound at once (≤ `onThreshold` ⇒ `.on`); an unmuted one plays it through
/// (≥ `offThreshold` ⇒ `.off`); between the two the answer is `.unknown`. The thresholds are the frozen defaults
/// (100 ms / 350 ms) pending the Appendix E-1 device measurement (Appendix C-23).
///
/// Preconditions, checked first and answered with `.unknown` without playing: not on the simulator, the ringer neither
/// rings nor keeps alive, and no audio session of ours is held (`blocker()` names the one that stopped the probe).
/// The probe has no time source and never sleeps: it suspends on the completion callback, which AudioToolbox calls
/// exactly once for every played sound, muted or not.
package struct SilentModeProbe: Sendable {
    /// Completion at or below this means Silent Mode is on.
    package static let onThreshold: Span = .seconds(0.1)
    /// Completion at or above this means Silent Mode is off.
    package static let offThreshold: Span = .seconds(0.35)
    /// The bundled 0.5 s of silence the probe plays.
    package static let resource = "ztron-probe-silent"

    /// Why the probe did not play (§7.5 preconditions).
    package enum Blocker: Hashable, Sendable {
        /// `SIMULATOR_DEVICE_NAME` is set: the simulator has no ringer switch.
        case simulator
        /// The ringer plays or keeps alive: its own session would distort the measurement.
        case ringerBusy
        /// An audio session of ours is held (a paused ring).
        case sessionHeld
    }

    private let ringer: AudioRinger?

    /// `ringer` is the rung-E ringer whose state the preconditions read; `nil` (tests) reads no ringer.
    package init(ringer: AudioRinger? = nil) {
        self.ringer = ringer
    }

    /// `true` when this process runs on the simulator.
    package static var isSimulator: Bool { ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil }

    /// The precondition that stops the probe right now, `nil` when it may play. The ringer is read first, so the
    /// ringer branches are observable on the simulator too (T-PRB-1).
    package func blocker() async -> Blocker? {
        if let ringer {
            if await ringer.isRinging { return .ringerBusy }
            if await ringer.isKeepingAlive { return .ringerBusy }
            if await ringer.holdsAudioSession { return .sessionHeld }
        }
        return Self.isSimulator ? .simulator : nil
    }

    /// `.on` / `.off` / `.unknown` per §7.5; `.unknown` without playing when a precondition fails or the sound cannot
    /// be created.
    package func probe() async -> Audibility.SilentMode {
        guard await blocker() == nil, let elapsed = await Self.measure() else { return .unknown }
        return Self.classify(elapsed: elapsed)
    }

    /// The §7.5 rule over a completion time.
    package static func classify(elapsed: Span) -> Audibility.SilentMode {
        if elapsed <= onThreshold { return .on }
        if elapsed >= offThreshold { return .off }
        return .unknown
    }

    /// One measurement (Appendix E-1): creates the system sound, plays it, measures `DispatchTime` from the play call
    /// to the completion callback, disposes the sound. `nil` when the bundled file is missing or the sound cannot be
    /// created. Plays regardless of the preconditions: the E-1 harness calls it on a device.
    package static func measure() async -> Span? {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "caf") else { return nil }
        var sound: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == kAudioServicesNoError else { return nil }
        let started = DispatchTime.now().uptimeNanoseconds
        let completed: UInt64 = await withCheckedContinuation { continuation in
            AudioServicesPlaySystemSoundWithCompletion(sound) {
                continuation.resume(returning: DispatchTime.now().uptimeNanoseconds)
            }
        }
        AudioServicesDisposeSystemSoundID(sound)
        return .seconds(Double(completed &- started) / 1_000_000_000)
    }
}
#endif
