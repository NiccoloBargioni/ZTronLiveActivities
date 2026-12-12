#if os(iOS)
import AVFAudio
import Foundation

/// Owns `AVAudioSession` activation and deactivation around a ring and the interruption observer (SPEC §6.4). P4.
package enum AudioSessionLease {}
#endif
