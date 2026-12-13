#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// Where rung A places its sound (SPEC §4.4 row A). `.standard` is the frozen rule (A1 only when the G6 probe showed
/// `Library/Sounds` to be honoured, else A2 for a bundled caf/wav/aiff, else the default tone); the other two force the
/// A1 placement for the Appendix E-2 probe, with and without the `.caf` extension (F-18).
package enum AlarmKitSoundPlacement: Hashable, Sendable {
    case standard
    case librarySounds
    case librarySoundsWithoutExtension
}

/// The AlarmKit rung's own state, kept outside the `AlarmKitRung` value (Appendix C-17): the UUID → `AlarmID` map the
/// system cannot give back (`alarmKitUUID` is a one-way SHA-256, §4.1), persisted beside the registry as
/// `Library/Application Support/ZTronLiveActivities/alarmkit-ids.json` with the registry's atomic-write discipline, the
/// sound placement override of the E-2 probe, and the description of the last configuration the rung scheduled.
///
/// Every entry carries the moment it was recorded, so a removal the system reports can be told apart from the cancel
/// half of a replacement (§4.1): an entry recorded after the snapshot that still held the alarm belongs to the new
/// alarm and is kept.
///
/// The private clock rung (§7.6, Appendix C-26) keeps its own map in a sibling file through `init(storageURL:fileName:)`:
/// the Clock hands out its alarm ids, so that rung needs the reverse lookup too (`uuidOnDisk(for:)`), synchronous
/// because `cancel`/`stop` are (§5.1).
package actor AlarmKitIDStore {
    /// One mapped alarm: its id and when the rung recorded it.
    package struct Entry: Hashable, Sendable, Codable {
        package let id: AlarmID
        package let recordedAt: Date

        package init(id: AlarmID, recordedAt: Date) {
            self.id = id
            self.recordedAt = recordedAt
        }
    }

    /// The file's shape; a newer major version is read as empty (the system's alarms then look foreign until they are
    /// scheduled again, which `scheduledIDs()` reports as `nil`-safe: unknown UUIDs are ignored).
    private struct File: Codable {
        static let version = 1
        var version = File.version
        var entries: [String: Entry] = [:]
    }

    /// `<storage>/Library/Application Support/ZTronLiveActivities/<fileName>`, `alarmkit-ids.json` by default.
    package nonisolated let url: URL
    private var loaded: [UUID: Entry]?
    private var placement = AlarmKitSoundPlacement.standard
    private var lastConfiguration: String?

    package init(storageURL: URL, fileName: String = "alarmkit-ids.json") {
        url = storageURL.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("ZTronLiveActivities", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    // MARK: Map

    /// Maps `uuid` to `id` from `date` on and writes the file; a write failure is `AlarmError.backend` (the schedule
    /// then fails and the ladder degrades, D-5).
    package func record(_ uuid: UUID, id: AlarmID, at date: Date) throws {
        var entries = load()
        entries[uuid] = Entry(id: id, recordedAt: date)
        loaded = entries
        try save(entries)
    }

    /// Drops the entry of `uuid` when it was recorded at or before `date` (a later entry is a replacement's new alarm).
    /// Returns the dropped id. A write failure is ignored: a stale entry only costs bytes.
    @discardableResult
    package func forget(_ uuid: UUID, recordedBy date: Date) -> AlarmID? {
        var entries = load()
        guard let entry = entries[uuid], entry.recordedAt <= date else { return nil }
        entries[uuid] = nil
        loaded = entries
        try? save(entries)
        return entry.id
    }

    /// The id behind `uuid`, or `nil` for an alarm of another library (§7.2: unknown UUIDs are ignored).
    package func id(for uuid: UUID) -> AlarmID? { load()[uuid]?.id }

    /// The ids behind the UUIDs the system holds; foreign UUIDs are dropped.
    package func ids(for uuids: [UUID]) -> Set<AlarmID> {
        let entries = load()
        return Set(uuids.compactMap { entries[$0]?.id })
    }

    /// Every mapped UUID with its entry, oldest first (the probe log and the tests read it).
    package func entries() -> [(uuid: UUID, entry: Entry)] {
        load().map { ($0.key, $0.value) }.sorted { $0.entry.recordedAt < $1.entry.recordedAt }
    }

    /// The reverse lookup, from the file as last written (every `record` writes before it returns): the UUID most
    /// recently recorded for `id`, or `nil`. Synchronous, for the synchronous `cancel`/`stop` of the private rung.
    package nonisolated func uuidOnDisk(for id: AlarmID) -> UUID? {
        Self.read(url).filter { $0.value.id == id }.max { $0.value.recordedAt < $1.value.recordedAt }?.key
    }

    // MARK: Probe seam

    /// The E-2 override; `.standard` is the §4.4 rule.
    package var soundPlacement: AlarmKitSoundPlacement { placement }

    package func overrideSound(_ placement: AlarmKitSoundPlacement) { self.placement = placement }

    /// What the rung last handed to `AlarmManager.schedule`, for the probe log.
    package var lastScheduledConfiguration: String? { lastConfiguration }

    package func noteScheduled(_ description: String) { lastConfiguration = description }

    // MARK: File

    private func load() -> [UUID: Entry] {
        if let loaded { return loaded }
        let entries = Self.read(url)
        loaded = entries
        return entries
    }

    /// The file's entries; unreadable, malformed or newer files read as empty.
    private nonisolated static func read(_ url: URL) -> [UUID: Entry] {
        var entries: [UUID: Entry] = [:]
        if let data = try? Data(contentsOf: url), let file = try? RegistryStore.decoder().decode(File.self, from: data),
           file.version <= File.version {
            for (key, entry) in file.entries {
                if let uuid = UUID(uuidString: key) { entries[uuid] = entry }
            }
        }
        return entries
    }

    private func save(_ entries: [UUID: Entry]) throws {
        let file = File(entries: Dictionary(uniqueKeysWithValues: entries.map { ($0.key.uuidString, $0.value) }))
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try RegistryStore.encoder().encode(file).write(to: url, options: .atomic)
        } catch {
            throw AlarmError.backend("writing the AlarmKit id map: \(error.localizedDescription)")
        }
    }
}
#endif
