#if os(iOS)
import CoreGraphics
import Foundation
import UserNotifications
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// The public value that fronts the engine (SPEC §6.2). Copies made by the mode verbs share the engine and differ
/// only in the flags they stamp on the alarms they schedule.
public struct AlarmCenter: Sendable {
    let engine: Engine<SystemServices>
    /// The services the engine was built over: the delegate object `activate()` installs (§7.1), the host manifest the
    /// deep link needs and the App Group the artwork goes to (the engine's own copy is actor-isolated).
    let services: SystemServices
    private(set) var keepAlive = false
    private(set) var criticalAlerts = false
    private(set) var forwarding = false

    init(engine: Engine<SystemServices>, services: SystemServices) {
        self.engine = engine
        self.services = services
    }

    /// The delegate object of the engine's services (§7.1), installed by `activate()`.
    var delegate: NotificationDelegate { services.delegate }

    /// The center over the one engine of this process (`SystemEngine.shared`, §2.1 exception).
    public static var system: AlarmCenter { AlarmCenter(engine: SystemEngine.shared, services: SystemEngine.services) }

    // MARK: Modes

    /// Rung E keep-alive (§6.4); needs `UIBackgroundModes: audio` in the host.
    public func keepingAliveInBackground() -> AlarmCenter { with { $0.keepAlive = true } }

    /// The host holds Apple's Critical Alerts entitlement: `requestAuthorization()` asks for it and rung C becomes eligible (D-1).
    public func withCriticalAlerts() -> AlarmCenter { with { $0.criticalAlerts = true } }

    /// `activate()` leaves `UNUserNotificationCenter.delegate` alone; the host forwards (§7.1).
    public func forwardingNotifications() -> AlarmCenter { with { $0.forwarding = true } }

    // MARK: Lifecycle

    /// Idempotent; call from `App.init` (R-08). Never prompts. Installs the notification delegate first, before any
    /// suspension, so a cold start from a notification reaches it (§7.1); a forwarding center leaves the delegate alone.
    public func activate() {
        if !forwarding { UNUserNotificationCenter.current().delegate = delegate }
        let engine = engine
        Task(priority: .userInitiated) { await engine.activate() }
    }

    /// §4.6 reconciliation on demand, for hosts without the SwiftUI modifiers.
    public func reconcile() {
        let engine = engine
        Task(priority: .userInitiated) { await engine.reconcile() }
    }

    // MARK: Scheduling

    public func schedule(_ alarm: Alarm) async throws -> AlarmTicket {
        try await engine.schedule(alarm, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
    }

    /// Returns at once; the system calls are issued within 50 ms (T-PRF-1). Idempotent.
    public func cancel(_ id: AlarmID) {
        let engine = engine
        Task(priority: .userInitiated) { await engine.cancel(id) }
    }

    public func cancelAll() {
        let engine = engine
        Task(priority: .userInitiated) { await engine.cancelAll() }
    }

    /// Silences the current ring and keeps future occurrences; a one-shot completes.
    public func stop(_ id: AlarmID) {
        let engine = engine
        Task(priority: .userInitiated) { await engine.stop(id) }
    }

    public func ticket(_ id: AlarmID) async -> AlarmTicket? { await engine.ticket(id) }

    public var tickets: [AlarmTicket] {
        get async { await engine.tickets }
    }

    // MARK: Observation

    public func events(of id: AlarmID) -> AsyncStream<AlarmEvent> {
        let engine = engine
        return AsyncStream { continuation in
            let task = Task {
                for await event in await engine.events(of: id) { continuation.yield(event) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public var events: AsyncStream<(id: AlarmID, event: AlarmEvent)> {
        let engine = engine
        return AsyncStream { continuation in
            let task = Task {
                for await pair in await engine.events() { continuation.yield(pair) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public var audibility: AsyncStream<Audibility> {
        let engine = engine
        return AsyncStream { continuation in
            let task = Task {
                for await value in await engine.audibility() { continuation.yield(value) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func probeAudibility() async -> Audibility { await engine.probeAudibility() }

    // MARK: Permissions and host plumbing

    /// The only call that prompts (§6.3).
    public func requestAuthorization() async -> Authorization {
        await engine.requestAuthorization(critical: criticalAlerts)
    }

    public var authorization: Authorization {
        get async { await engine.authorization() }
    }

    /// Writes `Artwork/<name>.png` to the App Group (`ZTronLiveActivitiesAppGroup`), longest side capped at 512 px,
    /// atomically; `name` is kept as `Alarm.artwork(_:)` keeps it (clipped to 64 characters). Throws `.backend` without a
    /// group, for an empty name or one holding a `/`, and for any failing CoreGraphics or ImageIO step (R-28).
    public func storeArtwork(_ image: CGImage, named name: String) throws {
        guard let group = services.appGroupURL else {
            throw AlarmError.backend("no App Group is declared (ZTronLiveActivitiesAppGroup)")
        }
        try ArtworkStore(appGroupURL: group).write(image, named: name)
    }

    /// Handles `<scheme>://ztron-alarm/stop/<id>` (§8.5), the 16.x Stop link, as the user's stop; `false` when the URL
    /// is not ours. The engine is activated first, as for the notification Stop action.
    public func handle(_ url: URL) -> Bool {
        guard let id = StopLink.alarmID(in: url, scheme: services.manifest.urlScheme) else { return false }
        let engine = engine
        Task(priority: .userInitiated) {
            await engine.activate()
            await engine.stop(id, by: .user)
        }
        return true
    }

    /// For forwarding hosts; true when the notification was ours. The Stop action and a dismissal stop the alarm as the
    /// user (`.stopped(.user)`, the remaining burst leaves the system); the default tap only opens the app, and the
    /// reconciliation at foreground does the rest. The engine is activated first: a Stop action launches the app in the
    /// background (F-12), where the registry may not be loaded yet.
    public func handle(_ response: UNNotificationResponse) -> Bool {
        handle(action: response.actionIdentifier, on: response.notification)
    }

    /// `handle(_:)` for an action identifier on a notification: the hosted tests drive this one with real presented
    /// notifications, because `UNNotificationResponse` has no public initialiser.
    func handle(action: String, on notification: UNNotification) -> Bool {
        guard let id = Self.alarmID(of: notification) else { return false }
        switch action {
        case NotificationRung.stopAction, UNNotificationDismissActionIdentifier:
            let engine = engine
            Task(priority: .userInitiated) {
                await engine.activate()
                await engine.stop(id, by: .user)
            }
        default:
            break
        }
        return true
    }

    /// For forwarding hosts; `[.banner, .list]` for ours (no `.sound`: rung E plays the full track, §6.4), `nil` otherwise.
    public func presentationOptions(for notification: UNNotification) -> UNNotificationPresentationOptions? {
        Self.alarmID(of: notification) == nil ? nil : [.banner, .list]
    }

    /// The alarm a notification of ours names through `userInfo["ztron.id"]`.
    static func alarmID(of notification: UNNotification) -> AlarmID? {
        (notification.request.content.userInfo[Materializer.idKey] as? String).map { AlarmID($0) }
    }

    // MARK: Helpers

    private func with(_ change: (inout AlarmCenter) -> Void) -> AlarmCenter {
        var copy = self
        change(&copy)
        return copy
    }
}
#endif
