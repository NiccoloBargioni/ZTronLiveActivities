import Foundation

/// `Library/Application Support/ZTronLiveActivities/registry.json`, versioned, atomic (SPEC §4.6).
package struct Registry: Hashable, Sendable, Codable {
    /// The format's major version; a newer file is `AlarmError.registryIncompatible`.
    package static let version = 1

    package var version: Int = Registry.version
    package var alarms: [ScheduledAlarm] = []

    package init() {}

    package init(alarms: [ScheduledAlarm]) { self.alarms = alarms }
}

/// Reads the registry once at `activate()` and writes it atomically after every mutation (SPEC §4.6, R-19).
package struct RegistryStore: Hashable, Sendable {
    /// The id under which registry failures reach the global event stream as `.failed` (the per-alarm id is unknown):
    /// an incompatible version at load, a write that could not be completed, a sound GC failure.
    package static let sentinelID = AlarmID("ztron.registry")

    /// Only the version is read before the format is trusted.
    private struct Header: Decodable { let version: Int }

    /// `<storage>/Library/Application Support/ZTronLiveActivities/registry.json`.
    package let url: URL

    package init(storageURL: URL) {
        url = storageURL.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("ZTronLiveActivities", isDirectory: true)
            .appendingPathComponent("registry.json", isDirectory: false)
    }

    /// The registry on disk; a missing file is the empty registry. A newer major version (§2.2) or an unreadable file
    /// gives the empty registry together with the error to report.
    package func load() -> (registry: Registry, failure: AlarmError?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (Registry(), nil) }
        do {
            let data = try Data(contentsOf: url)
            let header = try JSONDecoder().decode(Header.self, from: data)
            guard header.version <= Registry.version else {
                return (Registry(), .registryIncompatible(version: header.version))
            }
            return (try Self.decoder().decode(Registry.self, from: data), nil)
        } catch {
            return (Registry(), .backend("reading the registry: \(error.localizedDescription)"))
        }
    }

    /// Writes `registry` with `.atomic` (a temporary file renamed into place, so a reader never sees a partial file);
    /// a failure is `AlarmError.backend`.
    package func save(_ registry: Registry) throws {
        try SoundFailure.backend("writing the registry") {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder().encode(registry).write(to: url, options: .atomic)
        }
    }

    /// Sorted keys, so the same registry always gives the same bytes.
    package static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    package static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
