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

    /// `notificationDirectory/ztron-<digest>.caf`.
    package func notificationURL(for digest: String) -> URL {
        notificationDirectory.appendingPathComponent(notificationFileName(for: digest), isDirectory: false)
    }

    /// `playbackDirectory/<digest>.caf`: the float32 playback copy of a `.pcm` source (rule 3).
    package func playbackURL(for digest: String) -> URL {
        playbackDirectory.appendingPathComponent("\(digest).caf", isDirectory: false)
    }

    /// The `stat` behind rule 5: whether a file is already in place.
    package func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Creates both folders when they are missing; a failure is `AlarmError.backend`.
    package func ensureDirectories() throws {
        try SoundFailure.backend("creating the sound folders") {
            try FileManager.default.createDirectory(at: notificationDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: playbackDirectory, withIntermediateDirectories: true)
        }
    }

    /// Rule 6: deletes every `ztron-<digest>.caf` in the notification folder and every `<digest>.caf` in the playback folder
    /// whose digest is not in `digests`. Files that do not follow the two patterns are never touched; a missing folder holds
    /// nothing. Returns the removed files; a removal failure is `AlarmError.backend`.
    @discardableResult
    package func removeUnreferenced(keeping digests: Set<String>) throws -> [URL] {
        var removed: [URL] = []
        let folders: [(URL, (String) -> String?)] = [
            (notificationDirectory, Self.digest(ofNotificationFile:)),
            (playbackDirectory, Self.digest(ofPlaybackFile:)),
        ]
        for (directory, digest) in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names.sorted() {
                guard let found = digest(name), !digests.contains(found) else { continue }
                let url = directory.appendingPathComponent(name, isDirectory: false)
                try SoundFailure.backend("removing \(name)") { try FileManager.default.removeItem(at: url) }
                removed.append(url)
            }
        }
        return removed
    }

    /// The digest named by a `ztron-<digest>.caf` file name, or `nil` for any other name.
    static func digest(ofNotificationFile name: String) -> String? { digest(in: name, prefix: "ztron-") }

    /// The digest named by a `<digest>.caf` file name, or `nil` for any other name.
    static func digest(ofPlaybackFile name: String) -> String? { digest(in: name, prefix: "") }

    /// Sixteen lowercase hex characters between `prefix` and `.caf`, exactly as `SoundDigest.hex16` spells them.
    private static func digest(in name: String, prefix: String) -> String? {
        guard name.hasPrefix(prefix), name.hasSuffix(".caf") else { return nil }
        let digest = name.dropFirst(prefix.count).dropLast(4)
        guard digest.count == 16, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return String(digest)
    }
}
