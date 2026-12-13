#if os(iOS) && ZTRON_PRIVATE_ALARMS
import Foundation
import ZTronLiveActivitiesCore

/// One alarm the private clock manager holds, as the runtime seam reports it (SPEC §7.6, Appendix C-26).
package struct PrivateClockAlarm: Hashable, Sendable {
    package let id: UUID
    package let title: String

    package init(id: UUID, title: String) {
        self.id = id
        self.title = title
    }
}

/// The Clock alarm a one-shot or weekly alarm becomes (§7.6): minute precision, weekly days or none.
package struct PrivateClockPlacement: Hashable, Sendable {
    package let hour: Int
    package let minute: Int
    package let weekdays: Set<Weekday>

    package init(hour: Int, minute: Int, weekdays: Set<Weekday>) {
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
    }
}

/// The frozen numbers of rung B (§7.6) and its pure mapping, in one non-generic namespace the generic rung and state
/// share. Nothing here touches the runtime.
package enum PrivateClockRules {
    /// The author's cutoff (§7.6, frozen): the rung is never eligible above this version.
    package static let maximumVersion = OperatingSystemVersion(majorVersion: 16, minorVersion: 4, patchVersion: 99)
    /// The Appendix E-3 round trip (add, read back, remove) must finish within this span.
    package static let probeBudget = Span.seconds(2)
    /// The disabled alarm the probe adds and removes.
    package static let probeTitle = "ztron-probe"
    /// A Clock alarm names a time of day, not a date: a one-shot further ahead than this would ring a day early, so
    /// the mapping refuses it and the ladder degrades (D-5).
    package static let oneShotHorizon = Span.hours(24)

    /// `version ≤ maximumVersion`.
    package static func isWithinCutoff(_ version: OperatingSystemVersion) -> Bool {
        (version.majorVersion, version.minorVersion, version.patchVersion)
            <= (maximumVersion.majorVersion, maximumVersion.minorVersion, maximumVersion.patchVersion)
    }

    /// `date` rounded to the nearest whole minute (half a minute rounds up): 09:00:29 → 09:00, 09:00:31 → 09:01.
    package static func roundedToMinute(_ date: Date) -> Date {
        let minute = Span.minutes(1).seconds
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / minute).rounded() * minute)
    }

    /// The §7.6 mapping. `.clock(h, m, days)` is the time and the days; `.countdown`/`.fixed` is the fire date (the
    /// first occurrence the engine computed, else the schedule's own date) rounded to the nearest minute, pushed to the
    /// next minute when the rounding lands at or before `scheduledAt`, and refused beyond `oneShotHorizon`; `.periodic`
    /// never reaches a clock rung (D-6). Refusals throw `AlarmError.backend` and the ladder degrades (D-5).
    package static func placement(for alarm: ScheduledAlarm, calendar: Calendar = .autoupdatingCurrent) throws -> PrivateClockPlacement {
        let fireDate: Date
        switch alarm.schedule {
        case .clock(let hour, let minute, let days):
            return PrivateClockPlacement(hour: hour, minute: minute, weekdays: days)
        case .countdown(let span):
            fireDate = alarm.occurrences.first?.date ?? alarm.scheduledAt.addingTimeInterval(span.seconds)
        case .fixed(let date):
            fireDate = alarm.occurrences.first?.date ?? date
        case .periodic:
            throw AlarmError.backend("the Clock has no periodic alarms (D-6)")
        }
        var minute = roundedToMinute(fireDate)
        if minute <= alarm.scheduledAt { minute = minute.addingTimeInterval(Span.minutes(1).seconds) }
        guard minute.timeIntervalSince(alarm.scheduledAt) <= oneShotHorizon.seconds else {
            throw AlarmError.backend("a Clock alarm names a time of day; \(fireDate) is more than 24 h away")
        }
        let components = calendar.dateComponents([.hour, .minute], from: minute)
        return PrivateClockPlacement(hour: components.hour ?? 0, minute: components.minute ?? 0, weekdays: [])
    }

    /// A tolerated failure of `removeAlarm:`/`dismissAlarm:`: the alarm the caller wanted gone is already gone.
    package static func isMissingAlarm(_ error: any Error) -> Bool {
        let text = String(describing: error).lowercased()
        return text.contains("not found") || text.contains("no alarm") || text.contains("does not exist")
    }
}

/// Rung B's state, one per services value (like `AlarmKitIDStore`, Appendix C-17): the eligibility outcome of §7.6,
/// evaluated once per process on the first read and cached, the report `Documentation/probes.md` quotes, the Clock id
/// → `AlarmID` map, and the scheduling calls that need the runtime and the map together. Generic over the runtime seam
/// so the tests drive it with a fake (§1: no existential).
package actor PrivateClockState<Runtime: PrivateClockRuntime> {
    /// Eligible, or not and why (the reason is one line of the report).
    package enum Outcome: Hashable, Sendable {
        case eligible
        case ineligible(String)
    }

    package nonisolated let runtime: Runtime
    /// `Library/Application Support/ZTronLiveActivities/private-clock-ids.json`, beside the AlarmKit map.
    package nonisolated let ids: AlarmKitIDStore
    private var outcome: Outcome?
    private var lines: [String] = []
    private var lastPlaced: PrivateClockPlacement?

    package init(runtime: Runtime, storageURL: URL) {
        self.runtime = runtime
        ids = AlarmKitIDStore(storageURL: storageURL, fileName: "private-clock-ids.json")
    }

    // MARK: Eligibility (§7.6, evaluated once)

    /// The cached outcome; the first call runs the version check, the loader, the class resolution and the E-3 probe,
    /// stopping at the first failure (above the cutoff the loader is never called).
    package func evaluate() -> Outcome {
        if let outcome { return outcome }
        let result = probe()
        outcome = result
        return result
    }

    package var isEligible: Bool { evaluate() == .eligible }

    /// The lines of the evaluation, for `Documentation/probes.md` (E-3); empty before `evaluate()`.
    package var report: String { lines.joined(separator: "\n") }

    private func probe() -> Outcome {
        let version = runtime.operatingSystemVersion
        let cutoff = PrivateClockRules.maximumVersion
        lines.append("version: \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (cutoff \(cutoff.majorVersion).\(cutoff.minorVersion))")
        guard PrivateClockRules.isWithinCutoff(version) else {
            return fail("iOS \(version.majorVersion).\(version.minorVersion) is above the \(cutoff.majorVersion).\(cutoff.minorVersion) cutoff (§7.6, frozen); the loader was not called")
        }
        guard runtime.loadFramework() else { return fail("the private clock framework did not load") }
        lines.append("framework: loaded")
        guard runtime.resolveClasses() else { return fail("the manager or the alarm class did not resolve") }
        lines.append("classes: resolved")
        lines.append(contentsOf: runtime.resolvedSelectors().map { "selector: \($0)" })
        let start = runtime.uptimeNanoseconds
        do {
            let id = try runtime.addAlarm(title: PrivateClockRules.probeTitle, hour: 0, minute: 0, weekdays: [], enabled: false)
            let readBack = try runtime.alarms().contains { $0.id == id || $0.title == PrivateClockRules.probeTitle }
            try runtime.removeAlarm(id: id)
            let elapsed = Double(runtime.uptimeNanoseconds &- start) / 1_000_000_000
            lines.append("probe: add, read back (\(readBack ? "found" : "missing")), remove in \(Int(elapsed * 1000)) ms")
            guard readBack else { return fail("the probe alarm was not read back from the manager") }
            guard elapsed <= PrivateClockRules.probeBudget.seconds else {
                return fail("the probe took \(Int(elapsed * 1000)) ms, over the 2 s budget")
            }
        } catch {
            return fail("the probe failed: \(String(describing: error))")
        }
        lines.append("outcome: eligible")
        return .eligible
    }

    private func fail(_ reason: String) -> Outcome {
        lines.append("outcome: ineligible, \(reason)")
        return .ineligible(reason)
    }

    // MARK: Scheduling

    /// Maps the alarm (`PrivateClockRules.placement`), adds the Clock alarm and records its id; a map write that fails
    /// removes the alarm again so nothing is left unmapped. Not eligible ⇒ `.backend` (the ladder never asks then).
    package func schedule(_ alarm: ScheduledAlarm, calendar: Calendar = .autoupdatingCurrent) async throws {
        guard isEligible else { throw AlarmError.backend("the private clock rung is not eligible in this process") }
        let placement = try PrivateClockRules.placement(for: alarm, calendar: calendar)
        let uuid = try runtime.addAlarm(title: alarm.title, hour: placement.hour, minute: placement.minute,
                                        weekdays: placement.weekdays, enabled: true)
        do {
            try await ids.record(uuid, id: alarm.id, at: Date())
        } catch {
            try? runtime.removeAlarm(id: uuid)
            throw error
        }
        lastPlaced = placement
    }

    /// What `schedule` last handed to the runtime (the probe log and the tests read it).
    package var lastPlacement: PrivateClockPlacement? { lastPlaced }

    /// The §4.6 step (4) comparison: the mapped ids among the manager's alarms; `nil` when not eligible or unreadable.
    package func scheduledIDs() async -> Set<AlarmID>? {
        guard isEligible, let held = try? runtime.alarms() else { return nil }
        return await ids.ids(for: held.map(\.id))
    }
}
#endif
