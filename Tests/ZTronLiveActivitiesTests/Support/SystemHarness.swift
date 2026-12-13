#if os(iOS)
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The T-SYS tests run only inside the xcodegen test host (SPEC §13.2 P4, Appendix C-12): unhosted on a simulator,
/// `UNUserNotificationCenter.current()` traps, so the package scheme reports them skipped.
enum TestHostEnvironment {
    static let bundleIdentifier = "com.ztron.liveactivities.testhost"

    static var isHosted: Bool { Bundle.main.bundleIdentifier == bundleIdentifier }

    /// Hosted and the grant UI test ran: notifications are authorized, so rung D is eligible.
    static func isGranted() async -> Bool {
        guard isHosted else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    /// The 26.4 leg: AlarmKit exists (rung A, T-AK-*).
    static var isIOS26: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
}

/// One engine over the real rungs (`NotificationRung`, `AudioRinger`, and `AlarmKitRung` when `alarmKit` is asked for)
/// and a fresh container inside the test host's own container (`tmp/ztron-sys-<uuid>`), so `Library/Sounds`, the
/// registry and the AlarmKit id map never touch the host app's.
///
/// The host declares `NSAlarmKitUsageDescription` (P6), so on the 26.4 leg an alarm-grade one-shot would take rung A
/// (D-1); the T-SYS suites pin rungs C/D/E by dropping the key from their manifest, and the T-AK suites keep it.
struct SystemHarness: Sendable {
    let root: URL
    let services: SystemServices
    let engine: Engine<SystemServices>

    init(alarmKit: Bool = false, root: URL? = nil) {
        self.root = root ?? FileManager.default.temporaryDirectory.appendingPathComponent("ztron-sys-\(UUID().uuidString)", isDirectory: true)
        services = SystemServices(bundle: .main, manifest: Self.manifest(alarmKit: alarmKit), storageURL: self.root)
        engine = Engine(services: services)
    }

    /// The host's manifest, with `hasAlarmKitUsageDescription` as asked.
    static func manifest(alarmKit: Bool) -> HostManifest {
        let host = HostManifest(bundle: .main)
        return HostManifest(supportsLiveActivities: host.supportsLiveActivities, hasAlarmKitUsageDescription: alarmKit,
                            hasFocusUsageDescription: host.hasFocusUsageDescription, hasAudioBackgroundMode: host.hasAudioBackgroundMode,
                            urlScheme: host.urlScheme, appGroup: host.appGroup)
    }

    /// The public value over this engine.
    var center: AlarmCenter { AlarmCenter(engine: engine, services: services) }

    var notificationCenter: UNUserNotificationCenter { .current() }

    /// The center's pending requests of ours.
    func pending() async -> [UNNotificationRequest] {
        await notificationCenter.pendingNotificationRequests().filter { $0.identifier.hasPrefix("ztron.") }
    }

    func schedule(_ alarm: Alarm, keepAlive: Bool = false) async throws -> AlarmTicket {
        try await engine.schedule(alarm, keepAlive: keepAlive, criticalAlerts: false)
    }
}

/// Runs `body` on a fresh, activated harness; cancels everything, silences the ringer, clears the center and removes the
/// container afterwards. The hosted suites are serialized: they share one notification center.
func withSystemHarness(alarmKit: Bool = false, _ body: (SystemHarness) async throws -> Void) async throws {
    let harness = SystemHarness(alarmKit: alarmKit)
    await harness.engine.activate()
    var failure: Error?
    do {
        try await body(harness)
    } catch {
        failure = error
    }
    await harness.engine.cancelAll()
    await harness.services.ringer.stop()
    await harness.services.ringer.keepAlive(false)
    await harness.engine.shutdown()
    harness.notificationCenter.removeAllPendingNotificationRequests()
    harness.notificationCenter.removeAllDeliveredNotifications()
    try? FileManager.default.removeItem(at: harness.root)
    if let failure { throw failure }
}

/// Reads the next event of an iterator; records an issue when the stream ended.
@discardableResult
func next(_ events: inout AsyncStream<AlarmEvent>.Iterator, sourceLocation: SourceLocation = #_sourceLocation) async -> AlarmEvent? {
    let event = await events.next()
    if event == nil { Issue.record("the event stream ended early", sourceLocation: sourceLocation) }
    return event
}

/// Reads events until `expected` arrives or the stream ends; returns everything read before it.
@discardableResult
func collect(_ events: inout AsyncStream<AlarmEvent>.Iterator, until expected: AlarmEvent,
             sourceLocation: SourceLocation = #_sourceLocation) async -> [AlarmEvent] {
    var seen: [AlarmEvent] = []
    while let event = await events.next() {
        if event == expected { return seen }
        seen.append(event)
    }
    Issue.record("the stream ended before \(expected); saw \(seen)", sourceLocation: sourceLocation)
    return seen
}

/// Polls `condition` every 50 ms for at most `seconds` (the system's own asynchrony: delivery, removal); tests may sleep.
@discardableResult
func settle(seconds: Double = 5, until condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return await condition()
}

/// A value behind a lock, for the capturing delegate (tests may lock).
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func read<R>(_ body: (Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(value)
    }

    func modify(_ body: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&value)
    }
}
#endif
