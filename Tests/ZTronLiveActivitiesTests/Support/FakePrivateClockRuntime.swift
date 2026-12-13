#if os(iOS) && ZTRON_PRIVATE_ALARMS
import Foundation
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The private clock framework as a scripted fake (SPEC §7.6, Appendix C-27): the version, whether the framework
/// loads and the classes resolve, the alarms it holds, a latency added to its monotonic clock on every call (no
/// sleep), and switches that make `addAlarm`, `removeAlarm` or `dismissAlarm` throw or the read-back miss.
final class FakePrivateClockRuntime: PrivateClockRuntime, @unchecked Sendable {
    struct Held: Hashable {
        var title: String
        var hour: Int
        var minute: Int
        var weekdays: Set<Weekday>
        var enabled: Bool
    }

    struct State {
        var version = OperatingSystemVersion(majorVersion: 16, minorVersion: 4, patchVersion: 0)
        var loads = true
        var classesResolve = true
        var selectors = ["Manager addAlarm:", "Manager alarms", "Alarm setHour:"]
        /// Added to `uptime` by every runtime operation.
        var latencyNanoseconds: UInt64 = 1_000_000
        var uptime: UInt64 = 10_000_000_000
        var held: [UUID: Held] = [:]
        /// Alarms the manager lists that are not the package's (foreign ids are ignored by the map).
        var foreign: [PrivateClockAlarm] = []
        var listsAdded = true
        var addFailure: AlarmError?
        var removeFailure: AlarmError?
        var dismissFailure: AlarmError?
        var loadCalls = 0
        var addCalls = 0
        var listCalls = 0
        var removed: [UUID] = []
        var dismissed: [UUID] = []
    }

    private let lock = NSLock()
    private var state: State

    init(_ state: State = State()) { self.state = state }

    func read<R>(_ body: (State) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(state)
    }

    func modify(_ body: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&state)
    }

    private func tick() { modify { $0.uptime &+= $0.latencyNanoseconds } }

    // MARK: PrivateClockRuntime

    var operatingSystemVersion: OperatingSystemVersion { read(\.version) }

    var uptimeNanoseconds: UInt64 { read(\.uptime) }

    func loadFramework() -> Bool {
        modify { $0.loadCalls += 1 }
        return read(\.loads)
    }

    func resolveClasses() -> Bool { read(\.classesResolve) }

    func resolvedSelectors() -> [String] { read(\.selectors) }

    func addAlarm(title: String, hour: Int, minute: Int, weekdays: Set<Weekday>, enabled: Bool) throws -> UUID {
        tick()
        modify { $0.addCalls += 1 }
        if let failure = read(\.addFailure) { throw failure }
        let id = UUID()
        modify { $0.held[id] = Held(title: title, hour: hour, minute: minute, weekdays: weekdays, enabled: enabled) }
        return id
    }

    func alarms() throws -> [PrivateClockAlarm] {
        tick()
        modify { $0.listCalls += 1 }
        return read { state in
            let own = state.listsAdded ? state.held.map { PrivateClockAlarm(id: $0.key, title: $0.value.title) } : []
            return (own + state.foreign).sorted { $0.id.uuidString < $1.id.uuidString }
        }
    }

    func removeAlarm(id: UUID) throws {
        tick()
        modify { $0.removed.append(id) }
        if let failure = read(\.removeFailure) { throw failure }
        modify { $0.held[id] = nil }
    }

    func dismissAlarm(id: UUID) throws {
        tick()
        modify { $0.dismissed.append(id) }
        if let failure = read(\.dismissFailure) { throw failure }
    }

    // MARK: Reading

    var held: [UUID: Held] { read(\.held) }
    var loadCalls: Int { read(\.loadCalls) }
    var addCalls: Int { read(\.addCalls) }
    var removed: [UUID] { read(\.removed) }
    var dismissed: [UUID] { read(\.dismissed) }
}
#endif
