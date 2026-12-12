import Foundation

/// The sound an alarm plays (SPEC §4.2, §4.4).
public enum AlarmSound: Hashable, Sendable {
    /// The platform's default alert sound; in process, the package's bundled chime.
    case system
    /// A resource of `Bundle.main` by file name with extension (mp3, m4a, wav, aiff, caf).
    case bundled(String)
    /// Any readable audio file.
    case file(URL)
    /// Audio rendered in code.
    case pcm(PCMTrack)
    /// An asset the package already prepared (§4.4); what restored tickets report for `.pcm` sources.
    case prepared(SoundAsset)
}
