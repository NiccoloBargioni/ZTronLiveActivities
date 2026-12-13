#if os(iOS) && ZTRON_PRIVATE_ALARMS
import Foundation
import ObjectiveC
import ZTronLiveActivitiesCore

/// The operations rung B needs from the Clock's private framework (SPEC §7.6), behind a seam so the state machine and
/// the mapping are testable against a fake (Appendix C-26). Every operation is synchronous and fails soft: `false`,
/// an empty list or a thrown `AlarmError.backend`. Class and selector objects never cross the seam.
package protocol PrivateClockRuntime: Sendable {
    var operatingSystemVersion: OperatingSystemVersion { get }
    /// A monotonic reading for the probe's 2 s budget (a fake injects latency here, no sleep).
    var uptimeNanoseconds: UInt64 { get }
    func loadFramework() -> Bool
    /// Both the manager and the mutable alarm class resolve.
    func resolveClasses() -> Bool
    /// The §7.6 selectors that resolve right now, as `Class selector` lines; empty before the classes resolve.
    func resolvedSelectors() -> [String]
    /// Adds an alarm and returns the id the Clock gave it. Weekdays empty ⇒ one shot.
    func addAlarm(title: String, hour: Int, minute: Int, weekdays: Set<Weekday>, enabled: Bool) throws -> UUID
    func alarms() throws -> [PrivateClockAlarm]
    func removeAlarm(id: UUID) throws
    /// Stops alerting; a weekly alarm keeps its recurrence.
    func dismissAlarm(id: UUID) throws
}

/// The real seam: `MobileTimer.framework` through `dlopen`, `NSClassFromString`, `NSSelectorFromString` and
/// `@convention(c)` casts of `class_getMethodImplementation` (§7.6); no link-time symbol, no header. Every selector
/// and argument type here is unverified (F-19) and recorded by the Appendix E-3 probe. Stateless: a manager is made
/// per call. The completion-block variants are waited for with a `DispatchGroup` bounded by the probe budget.
package struct SystemPrivateClockRuntime: PrivateClockRuntime {
    static let frameworkPath = "/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer"
    static let managerClassName = "MTAlarmManager"
    static let alarmClassName = "MTMutableAlarm"
    static let managerSelectors = ["alloc", "init", "addAlarm:", "addAlarm:withCompletionBlock:", "alarms", "alarmsWithCompletion:",
                                   "removeAlarm:", "dismissAlarm:"]
    static let alarmSelectors = ["init", "setHour:", "setMinute:", "setTitle:", "setEnabled:", "setRepeatSchedule:", "alarmID", "title"]

    private typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias ObjectCall = @convention(c) (AnyObject, Selector, AnyObject) -> Void
    private typealias BlockCall = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Void
    private typealias IntSetter = @convention(c) (AnyObject, Selector, Int) -> Void
    private typealias UIntSetter = @convention(c) (AnyObject, Selector, UInt) -> Void
    private typealias BoolSetter = @convention(c) (AnyObject, Selector, Bool) -> Void

    /// What a completion block handed back, kept until the bounded wait returns.
    private final class Box: @unchecked Sendable {
        var objects: [AnyObject] = []
    }

    package init() {}

    package var operatingSystemVersion: OperatingSystemVersion { ProcessInfo.processInfo.operatingSystemVersion }

    package var uptimeNanoseconds: UInt64 { DispatchTime.now().uptimeNanoseconds }

    package func loadFramework() -> Bool { dlopen(Self.frameworkPath, RTLD_NOW) != nil }

    package func resolveClasses() -> Bool { managerClass != nil && alarmClass != nil }

    private var managerClass: AnyClass? { NSClassFromString(Self.managerClassName) }

    private var alarmClass: AnyClass? { NSClassFromString(Self.alarmClassName) }

    package func resolvedSelectors() -> [String] {
        var lines: [String] = []
        if let manager = managerClass {
            lines += Self.managerSelectors.filter { Self.responds(manager, to: $0) }.map { "\(Self.managerClassName) \($0)" }
        }
        if let alarm = alarmClass {
            lines += Self.alarmSelectors.filter { Self.responds(alarm, to: $0) }.map { "\(Self.alarmClassName) \($0)" }
        }
        return lines
    }

    /// Instance methods on the class, `alloc` on its metaclass.
    private static func responds(_ cls: AnyClass, to name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        if name == "alloc" { return class_respondsToSelector(object_getClass(cls), selector) }
        return class_respondsToSelector(cls, selector)
    }

    // MARK: Operations

    package func addAlarm(title: String, hour: Int, minute: Int, weekdays: Set<Weekday>, enabled: Bool) throws -> UUID {
        let manager = try instance(of: managerClass, named: Self.managerClassName)
        let alarm = try instance(of: alarmClass, named: Self.alarmClassName)
        try call(alarm, "setTitle:", as: ObjectCall.self) { $0(alarm, $1, title as NSString) }
        try call(alarm, "setHour:", as: IntSetter.self) { $0(alarm, $1, hour) }
        try call(alarm, "setMinute:", as: IntSetter.self) { $0(alarm, $1, minute) }
        try call(alarm, "setEnabled:", as: BoolSetter.self) { $0(alarm, $1, enabled) }
        if !weekdays.isEmpty {
            try call(alarm, "setRepeatSchedule:", as: UIntSetter.self) { $0(alarm, $1, Self.repeatMask(weekdays)) }
        }
        let id = try alarmID(of: alarm)
        if let (add, selector) = try? implementation(manager, "addAlarm:", as: ObjectCall.self) {
            add(manager, selector, alarm)
            return id
        }
        let (add, selector) = try implementation(manager, "addAlarm:withCompletionBlock:", as: BlockCall.self)
        let group = DispatchGroup()
        group.enter()
        let completion: @convention(block) (AnyObject?, AnyObject?) -> Void = { _, _ in group.leave() }
        add(manager, selector, alarm, unsafeBitCast(completion, to: AnyObject.self))
        try Self.wait(group, for: "addAlarm:withCompletionBlock:")
        return id
    }

    package func alarms() throws -> [PrivateClockAlarm] {
        try alarmObjects().compactMap { object in
            guard let id = try? alarmID(of: object) else { return nil }
            return PrivateClockAlarm(id: id, title: (try? string(object, "title")) ?? "")
        }
    }

    package func removeAlarm(id: UUID) throws { try perform("removeAlarm:", on: id) }

    package func dismissAlarm(id: UUID) throws { try perform("dismissAlarm:", on: id) }

    /// `-[MTAlarmManager removeAlarm:]` / `dismissAlarm:` with the alarm object found by id; a missing alarm throws a
    /// "not found" the rung tolerates.
    private func perform(_ name: String, on id: UUID) throws {
        let manager = try instance(of: managerClass, named: Self.managerClassName)
        guard let alarm = try alarmObjects().first(where: { (try? alarmID(of: $0)) == id }) else {
            throw AlarmError.backend("alarm \(id.uuidString) not found in the manager")
        }
        try call(manager, name, as: ObjectCall.self) { $0(manager, $1, alarm) }
    }

    /// `-alarms`, else `-alarmsWithCompletion:` waited for within the probe budget.
    private func alarmObjects() throws -> [AnyObject] {
        let manager = try instance(of: managerClass, named: Self.managerClassName)
        if let (getter, selector) = try? implementation(manager, "alarms", as: Getter.self) {
            return getter(manager, selector)?.takeUnretainedValue() as? [AnyObject] ?? []
        }
        let (list, selector) = try implementation(manager, "alarmsWithCompletion:", as: ObjectCall.self)
        let group = DispatchGroup()
        let box = Box()
        group.enter()
        let completion: @convention(block) (AnyObject?) -> Void = { result in
            box.objects = result as? [AnyObject] ?? []
            group.leave()
        }
        list(manager, selector, unsafeBitCast(completion, to: AnyObject.self))
        try Self.wait(group, for: "alarmsWithCompletion:")
        return box.objects
    }

    // MARK: Runtime plumbing

    /// `+alloc`/`-init` through `NSObject.Type`, which is what the dynamic class is.
    private func instance(of cls: AnyClass?, named name: String) throws -> AnyObject {
        guard let type = cls as? NSObject.Type else { throw AlarmError.backend("\(name) did not resolve") }
        return type.init()
    }

    /// The method's implementation as the C function type `type`, or `.backend` when the selector is missing.
    private func implementation<Function>(_ target: AnyObject, _ name: String, as type: Function.Type) throws -> (Function, Selector) {
        let selector = NSSelectorFromString(name)
        guard let cls = object_getClass(target), class_respondsToSelector(cls, selector),
              let imp = class_getMethodImplementation(cls, selector) else {
            throw AlarmError.backend("\(name) did not resolve")
        }
        return (unsafeBitCast(imp, to: type), selector)
    }

    private func call<Function>(_ target: AnyObject, _ name: String, as type: Function.Type,
                                _ body: (Function, Selector) -> Void) throws {
        let (function, selector) = try implementation(target, name, as: type)
        body(function, selector)
    }

    private func alarmID(of alarm: AnyObject) throws -> UUID {
        let (getter, selector) = try implementation(alarm, "alarmID", as: Getter.self)
        guard let id = getter(alarm, selector)?.takeUnretainedValue() as? UUID else {
            throw AlarmError.backend("alarmID returned no UUID")
        }
        return id
    }

    private func string(_ target: AnyObject, _ name: String) throws -> String {
        let (getter, selector) = try implementation(target, name, as: Getter.self)
        return getter(target, selector)?.takeUnretainedValue() as? String ?? ""
    }

    private static func wait(_ group: DispatchGroup, for name: String) throws {
        guard group.wait(timeout: .now() + PrivateClockRules.probeBudget.seconds) == .success else {
            throw AlarmError.backend("\(name) did not complete within the probe budget")
        }
    }

    /// The repeat bitmask guess the probe records: Monday = bit 0 … Sunday = bit 6 (unverified, F-19).
    package static func repeatMask(_ weekdays: Set<Weekday>) -> UInt {
        weekdays.reduce(0) { $0 | (1 << UInt((($1.rawValue + 5) % 7))) }
    }
}

/// Rung B over a `PrivateClockState` (SPEC §7.6): the Clock app's alarms, iOS ≤ 16.4 only, probe-first. Compiled only
/// with ZTRON_PRIVATE_ALARMS=1; default builds carry none of this text (T-PRV-1). Eligibility is the state's, evaluated
/// once per process; `updates` polls nothing (reconciliation finds a user's removal through `scheduledIDs()`); the sound
/// is the system tone (`Delivery.customSoundInBackground == false`), so `sound:` is not read.
package struct PrivateClockRung<Runtime: PrivateClockRuntime>: ClockBackend {
    package let state: PrivateClockState<Runtime>

    package init(state: PrivateClockState<Runtime>) { self.state = state }

    package var rung: DeliveryRung? {
        get async { await state.isEligible ? .privateClock : nil }
    }

    /// `.authorized` when eligible (there is no permission to ask for), `.unavailable` otherwise.
    package func authorization() async -> Authorization.Status { await state.isEligible ? .authorized : .unavailable }

    /// Nothing prompts; the answer is `authorization()`.
    package func requestAuthorization() async -> Authorization.Status { await authorization() }

    package func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws { try await state.schedule(alarm) }

    /// `removeAlarm:` on the mapped Clock alarm, then the map forgets it; an unmapped or already missing alarm is no
    /// failure for the caller. Synchronous (§5.1): the map is read from disk, the runtime call is synchronous.
    package func cancel(_ id: AlarmID) throws {
        guard let uuid = state.ids.uuidOnDisk(for: id) else { return }
        let now = Date()
        let ids = state.ids
        Task { await ids.forget(uuid, recordedBy: now) }
        try Self.tolerating { try state.runtime.removeAlarm(id: uuid) }
    }

    /// `dismissAlarm:`: ends alerting, a weekly alarm keeps its recurrence and its map entry.
    package func stop(_ id: AlarmID) throws {
        guard let uuid = state.ids.uuidOnDisk(for: id) else { return }
        try Self.tolerating { try state.runtime.dismissAlarm(id: uuid) }
    }

    /// Finishes at once (§7.6: the rung polls nothing).
    package var updates: AsyncStream<ClockBackendUpdate> {
        AsyncStream { continuation in continuation.finish() }
    }

    package func scheduledIDs() async -> Set<AlarmID>? { await state.scheduledIDs() }

    private static func tolerating(_ body: () throws -> Void) throws {
        do {
            try body()
        } catch {
            if PrivateClockRules.isMissingAlarm(error) { return }
            if let failure = error as? AlarmError { throw failure }
            throw AlarmError.backend(String(describing: error))
        }
    }
}
#endif
