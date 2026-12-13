#if os(iOS)
import ActivityKit
import AlarmKit
import Foundation
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// Rung A over `AlarmManager.shared` (SPEC §7.2, F-1 … F-4). The value is built per call by `SystemClockBackend`; its
/// state (the UUID → `AlarmID` map, the probe's sound override) lives in the shared `AlarmKitIDStore` (Appendix C-17).
///
/// This is the one library file allowed to meet Apple's `(any LiveActivityIntent)?` argument (§2.1); it never stores
/// an existential of its own.
@available(iOS 26.0, *)
package struct AlarmKitRung: ClockBackend {
    /// Whether `.named` resolves a file in `Library/Sounds` (rung A1); frozen `false` until the G6 probe says otherwise
    /// (Appendix C: `A1 = pending device check`, the A2/default rule is in force).
    package static let librarySoundsHonoured = false

    /// One snapshot of `alarmUpdates` against the previous one (§7.2).
    package enum Change: Hashable, Sendable {
        case scheduled(UUID)
        case alerting(UUID)
        case removed(UUID)
    }

    package let store: AlarmKitIDStore

    package init(store: AlarmKitIDStore) { self.store = store }

    private var manager: AlarmManager { .shared }

    /// The framework is present on 26+: the ladder decides from `authorization()` (D-1).
    package var rung: DeliveryRung? {
        get async { .alarmKit }
    }

    package func authorization() async -> Authorization.Status {
        Self.status(manager.authorizationState)
    }

    /// The only prompting call of this rung (§6.3 step 2); a throw reads as `.denied`.
    package func requestAuthorization() async -> Authorization.Status {
        do {
            return Self.status(try await manager.requestAuthorization())
        } catch {
            return .denied
        }
    }

    /// `notDetermined / denied / authorized` as the package's statuses; anything newer is `.unavailable`.
    package static func status(_ state: AlarmManager.AuthorizationState) -> Authorization.Status {
        switch state {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        @unknown default: return .unavailable
        }
    }

    // MARK: Schedule, cancel, stop

    /// Maps the alarm (§7.2), records `alarmKitUUID → id` first (so a crash between the two leaves at most a stale
    /// entry, never an unmapped system alarm), then `schedule(id:configuration:)`. `maximumLimitReached` is
    /// `.alarmLimitReached`; any other failure is `.backend` (the ladder degrades either way, D-5).
    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws {
        let placement = await store.soundPlacement
        let configuration = try Self.configuration(for: alarm, sound: sound, placement: placement)
        let uuid = alarm.id.alarmKitUUID
        try await store.record(uuid, id: alarm.id, at: Date())
        do {
            _ = try await manager.schedule(id: uuid, configuration: configuration)
        } catch {
            await store.forget(uuid, recordedBy: Date())
            throw Self.translate(error)
        }
        await store.noteScheduled(Self.describe(alarm, soundName: Self.soundName(for: sound, placement: placement)))
    }

    /// `AlarmManager.cancel(id:)`; the map entry goes with it (asynchronously, the call is synchronous by F-1, and only
    /// if nothing newer was recorded). A missing alarm is no failure for the caller; anything else is `.backend`.
    package func cancel(_ id: AlarmID) throws {
        let uuid = id.alarmKitUUID
        let now = Date()
        let store = store
        Task { await store.forget(uuid, recordedBy: now) }
        try Self.tolerating { try manager.cancel(id: uuid) }
    }

    /// `AlarmManager.stop(id:)`: ends alerting; a weekly alarm keeps its recurrence, a one-shot leaves the system
    /// (the `updates` diff then prunes its entry). A missing alarm is no failure for the caller.
    package func stop(_ id: AlarmID) throws {
        try Self.tolerating { try manager.stop(id: id.alarmKitUUID) }
    }

    /// `alarms` is the one-shot comparison of §4.6 step (4); `nil` when the system cannot list them.
    package func scheduledIDs() async -> Set<AlarmID>? {
        guard let alarms = try? manager.alarms else { return nil }
        return await store.ids(for: alarms.map(\.id))
    }

    // MARK: Updates

    /// `alarmUpdates` diffed against the previous snapshot (§7.2): `.alerting` for an alarm newly in `.alerting`,
    /// `.removed` for one that disappeared, `.scheduled` for a new one. Foreign UUIDs are ignored; a disappearance of an
    /// entry recorded after the snapshot that held it is the cancel half of a replacement and is swallowed. The system's
    /// alarms are read only once the user has authorized the app (`authorizationUpdates` first).
    package var updates: AsyncStream<ClockBackendUpdate> {
        let store = store
        return AsyncStream { continuation in
            let task = Task {
                let manager = AlarmManager.shared
                if manager.authorizationState != .authorized {
                    for await state in manager.authorizationUpdates where state == .authorized { break }
                }
                var previous: [UUID: AlarmKit.Alarm.State] = [:]
                var previousReceipt = Date.distantPast
                for await alarms in manager.alarmUpdates {
                    let receipt = Date()
                    let current = Self.states(of: alarms)
                    for change in Self.diff(previous: previous, current: current) {
                        switch change {
                        case .scheduled(let uuid):
                            if let id = await store.id(for: uuid) { continuation.yield(.scheduled(id)) }
                        case .alerting(let uuid):
                            if let id = await store.id(for: uuid) { continuation.yield(.alerting(id)) }
                        case .removed(let uuid):
                            if let id = await store.forget(uuid, recordedBy: previousReceipt) { continuation.yield(.removed(id)) }
                        }
                    }
                    previous = current
                    previousReceipt = receipt
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The states by id of one `alarmUpdates` snapshot (a repeated id keeps its last state).
    package static func states(of alarms: [AlarmKit.Alarm]) -> [UUID: AlarmKit.Alarm.State] {
        Dictionary(alarms.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })
    }

    /// The pure diff, sorted by UUID so the same snapshots give the same changes (R-23).
    package static func diff(previous: [UUID: AlarmKit.Alarm.State], current: [UUID: AlarmKit.Alarm.State]) -> [Change] {
        var changes: [Change] = []
        for (uuid, state) in current {
            let before = previous[uuid]
            if before == nil { changes.append(.scheduled(uuid)) }
            if state == .alerting, before != .alerting { changes.append(.alerting(uuid)) }
        }
        for uuid in previous.keys where current[uuid] == nil { changes.append(.removed(uuid)) }
        return changes.sorted { $0.uuid.uuidString < $1.uuid.uuidString || ($0.uuid == $1.uuid && $0.order < $1.order) }
    }

    // MARK: Mapping

    /// The §7.2 configuration: countdown, fixed or relative schedule, the attributes with `ZTronAlarmMetadata`,
    /// `StopAlarmIntent` as the stop intent, the sound per `placement`. A periodic alarm never reaches rung A (D-6);
    /// the mapping stays total by throwing `.backend`. `AlarmConfiguration` exposes nothing once built, so the pieces
    /// are separate functions the mapping tests read.
    package static func configuration(for alarm: ScheduledAlarm, sound: SoundAsset, placement: AlarmKitSoundPlacement)
        throws -> AlarmManager.AlarmConfiguration<ZTronAlarmMetadata> {
        AlarmManager.AlarmConfiguration(countdownDuration: countdownDuration(for: alarm.schedule),
                                        schedule: try schedule(for: alarm.schedule), attributes: attributes(for: alarm),
                                        stopIntent: StopAlarmIntent(alarmID: alarm.id), secondaryIntent: nil,
                                        sound: Self.sound(for: sound, placement: placement))
    }

    /// `.countdown(s)` → `preAlert: s, postAlert: nil`; every other schedule has none.
    package static func countdownDuration(for schedule: Schedule) -> AlarmKit.Alarm.CountdownDuration? {
        guard case .countdown(let span) = schedule else { return nil }
        return .init(preAlert: span.seconds, postAlert: nil)
    }

    /// `.fixed(d)` → `.fixed(d)`; `.clock(h, m, days)` → `.relative(time, .never | .weekly(days))` with the days in
    /// Calendar order; `.countdown` → `nil`; `.periodic` throws `.backend` (D-6).
    package static func schedule(for schedule: Schedule) throws -> AlarmKit.Alarm.Schedule? {
        switch schedule {
        case .countdown:
            return nil
        case .fixed(let date):
            return .fixed(date)
        case .clock(let hour, let minute, let days):
            let repeats: AlarmKit.Alarm.Schedule.Relative.Recurrence = days.isEmpty
                ? .never
                : .weekly(days.sorted { $0.rawValue < $1.rawValue }.map(Self.localeWeekday))
            return .relative(.init(time: .init(hour: hour, minute: minute), repeats: repeats))
        case .periodic:
            throw AlarmError.backend("AlarmKit has no periodic alarms (D-6)")
        }
    }

    /// The §7.2 attributes: the alert presentation titled with the alarm's title and a white "Stop" button with
    /// `stop.fill`, the countdown presentation only for a `.countdown` schedule (the simulator's AlarmKit rejects a
    /// scheduled alarm that carries one, Appendix C-18), no paused presentation, `ZTronAlarmMetadata`, orange tint.
    package static func attributes(for alarm: ScheduledAlarm) -> AlarmAttributes<ZTronAlarmMetadata> {
        let title = LocalizedStringResource(stringLiteral: alarm.title)
        let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
        let countdown: AlarmPresentation.Countdown? = countdownDuration(for: alarm.schedule) == nil ? nil : .init(title: title)
        let presentation = AlarmPresentation(alert: .init(title: title, stopButton: stop), countdown: countdown, paused: nil)
        let metadata = ZTronAlarmMetadata(alarmID: alarm.id, title: alarm.title, subtitle: alarm.subtitle, artworkName: alarm.artworkName)
        return AlarmAttributes(presentation: presentation, metadata: metadata, tintColor: .orange)
    }

    /// §4.4 row A: A1 (`Library/Sounds` by name) only when the probe showed it honoured, A2 (a bundled caf/wav/aiff by
    /// name), else the default tone. The E-2 placements force A1 with and without the extension.
    package static func sound(for asset: SoundAsset, placement: AlarmKitSoundPlacement) -> AlertConfiguration.AlertSound {
        soundName(for: asset, placement: placement).map { .named($0) } ?? .default
    }

    /// The name `sound(for:placement:)` hands to `.named`, or `nil` for `.default`.
    package static func soundName(for asset: SoundAsset, placement: AlarmKitSoundPlacement) -> String? {
        switch placement {
        case .librarySounds:
            if let name = asset.notificationFileName { return name }
        case .librarySoundsWithoutExtension:
            if let name = asset.notificationFileName { return String(name.dropLast(4)) }
        case .standard:
            break
        }
        if librarySoundsHonoured, let name = asset.notificationFileName { return name }
        return asset.bundledFileName
    }

    /// Calendar numbering (§4.2) to `Locale.Weekday`.
    package static func localeWeekday(_ day: Weekday) -> Locale.Weekday {
        switch day {
        case .sunday: return .sunday
        case .monday: return .monday
        case .tuesday: return .tuesday
        case .wednesday: return .wednesday
        case .thursday: return .thursday
        case .friday: return .friday
        case .saturday: return .saturday
        }
    }

    /// `maximumLimitReached` → `.alarmLimitReached` (F-2); anything else keeps its description in `.backend`.
    package static func translate(_ error: any Error) -> AlarmError {
        if let failure = error as? AlarmManager.AlarmError, failure == .maximumLimitReached { return .alarmLimitReached }
        if let failure = error as? AlarmError { return failure }
        return .backend(String(describing: error))
    }

    /// Runs a synchronous manager call; an error about an alarm the system does not hold is swallowed (the caller
    /// wanted it gone), any other becomes `.backend`.
    private static func tolerating(_ body: () throws -> Void) throws {
        do {
            try body()
        } catch {
            if isMissingAlarm(error) { return }
            throw translate(error)
        }
    }

    /// AlarmKit publishes no "not found" case (F-2): the simulator answers `cancel`/`stop` of an alarm it does not
    /// hold with `com.apple.AlarmKit.Alarm` code 0 and no text (Appendix C-18); a daemon text naming the condition
    /// counts too.
    package static func isMissingAlarm(_ error: any Error) -> Bool {
        let failure = error as NSError
        if failure.domain == "com.apple.AlarmKit.Alarm", failure.code == 0 { return true }
        let text = String(describing: error).lowercased()
        return text.contains("not found") || text.contains("notfound") || text.contains("no alarm") || text.contains("does not exist")
    }

    /// The probe log's line: what reached `AlarmManager.schedule`.
    package static func describe(_ alarm: ScheduledAlarm, soundName: String?) -> String {
        let soundText = soundName.map { "named(\"\($0)\")" } ?? "default"
        let placement: String
        switch alarm.schedule {
        case .countdown(let span): placement = "countdown \(span.seconds) s"
        case .fixed(let date): placement = "fixed \(date.timeIntervalSince1970)"
        case .clock(let hour, let minute, let days): placement = "relative \(hour):\(minute) weekly \(days.map(\.rawValue).sorted())"
        case .periodic: placement = "periodic"
        }
        return "AlarmKit id \(alarm.id.alarmKitUUID.uuidString) \(placement) sound \(soundText)"
    }
}

@available(iOS 26.0, *)
extension AlarmKitRung.Change {
    /// The UUID the change is about.
    package var uuid: UUID {
        switch self {
        case .scheduled(let uuid), .alerting(let uuid), .removed(let uuid): return uuid
        }
    }

    /// Scheduled before alerting before removed, for the sort.
    fileprivate var order: Int {
        switch self {
        case .scheduled: return 0
        case .alerting: return 1
        case .removed: return 2
        }
    }
}
#endif
