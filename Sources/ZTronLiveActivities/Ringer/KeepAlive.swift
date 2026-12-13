#if os(iOS)
import AVFAudio
import Foundation
import ZTronLiveActivitiesCore

/// The opt-in silent loop that keeps the app alive within two hours of a fire (SPEC §6.4): `ztron-probe-silent.caf`
/// at volume 0, looping, over a `.mixWithOthers` session. The engine decides when (`Engine.updateKeepAlive`); the
/// ringer plays it; the host must declare `UIBackgroundModes: audio`, else `AudioRinger.keepAlive` is a no-op.
package enum KeepAlive {
    /// Keep-alive starts only when the soonest fire is within this horizon.
    package static let horizon: Span = .hours(2)
    /// The bundled silence (0.5 s).
    package static let resource = "ztron-probe-silent"

    /// A player over the silence, looping forever at volume 0; `AlarmError.soundUnreadable` when the bundle lacks it.
    static func makePlayer() throws -> AVAudioPlayer {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "caf") else {
            throw AlarmError.soundUnreadable("\(resource).caf is missing from the package bundle")
        }
        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(contentsOf: url)
        } catch {
            throw AlarmError.soundUnreadable("\(resource).caf: \(error.localizedDescription)")
        }
        player.numberOfLoops = -1
        player.volume = 0
        return player
    }
}
#endif
