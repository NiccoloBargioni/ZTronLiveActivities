#if os(iOS)
import AVFAudio
import Foundation
import ZTronLiveActivitiesCore

/// Rung E: `AVAudioPlayer` over the asset's playback file or the bundled chime (SPEC §7.4). P4.
package actor AudioRinger: AlarmRinger {
    package init() {}

    package func ring(_ asset: SoundAsset, loop: Bool, ducking: Bool) async throws {
        throw AlarmError.backend("the audio ringer arrives at P4")
    }

    package func stop() async {}

    package var isRinging: Bool { false }

    package func keepAlive(_ on: Bool) async {}
}
#endif
