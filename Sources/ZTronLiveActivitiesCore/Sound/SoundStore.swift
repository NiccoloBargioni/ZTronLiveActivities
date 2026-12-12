import Foundation

/// Where prepared sounds live (SPEC §4.4): both folders are inside the app's own container (`AlarmServices.storageURL`).
package struct SoundStore: Hashable, Sendable {
    /// The app container root.
    package let storageURL: URL

    package init(storageURL: URL) { self.storageURL = storageURL }

    /// `Library/Sounds`: the one place both ordinary and critical notification sounds resolve from (F-9).
    package var notificationDirectory: URL {
        storageURL.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("Sounds", isDirectory: true)
    }

    /// `Library/Application Support/ZTronLiveActivities/Sounds`: full-length files for in-process playback.
    package var playbackDirectory: URL {
        storageURL.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("ZTronLiveActivities", isDirectory: true)
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    /// The notification file name for a digest.
    package func notificationFileName(for digest: String) -> String { "ztron-\(digest).caf" }

    // P2 implements the directory creation, the existence checks and the GC (§4.4 rule 6).
}
