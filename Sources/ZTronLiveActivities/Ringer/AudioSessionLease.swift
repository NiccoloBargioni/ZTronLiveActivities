#if os(iOS)
import AVFAudio
import Foundation
import ZTronLiveActivitiesCore

/// `AVAudioSession` around rung E (SPEC §6.4, §7.4): `.playback` / `.default` so a ring survives Silent Mode (F-16),
/// `.duckOthers` for an alarm-grade ring and `.mixWithOthers` for chimes and the keep-alive loop, activation right
/// before playback, deactivation with `.notifyOthersOnDeactivation` afterwards, and the interruption payloads. A
/// namespace of synchronous calls; `AudioRinger` sequences them on its executor.
package enum AudioSessionLease {
    /// What an `AVAudioSession.interruptionNotification` says.
    package enum Interruption: Hashable, Sendable {
        case began
        case ended(shouldResume: Bool)
    }

    /// Configures and activates the session; a refusal is `AlarmError.backend`.
    package static func activate(ducking: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: ducking ? [.duckOthers] : [.mixWithOthers])
            try session.setActive(true)
        } catch {
            throw AlarmError.backend("audio session: \(error.localizedDescription)")
        }
    }

    /// Deactivates with `.notifyOthersOnDeactivation`; a refusal (nothing of ours was active) changes nothing.
    package static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// The interruption an `AVAudioSession.interruptionNotification` carries; `nil` when the payload is malformed.
    package static func interruption(of note: Notification) -> Interruption? {
        let userInfo = note.userInfo
        guard let raw = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
        switch type {
        case .began:
            return .began
        case .ended:
            let raw = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            return .ended(shouldResume: AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume))
        @unknown default:
            return nil
        }
    }
}
#endif
