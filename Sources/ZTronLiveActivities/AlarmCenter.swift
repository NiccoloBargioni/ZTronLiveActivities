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
    /// Returns at once; the engine then treats the app as foreground (D-9) and probes audibility (§7.5).
    public func reconcile() {
        let engine = engine
        Task(priority: .userInitiated) { await engine.reconcile() }
    }

    // MARK: Scheduling

    /// Schedules `alarm` on the highest eligible rung (D-1 … D-5) with this center's mode flags; never prompts (D-4).
    /// An id already scheduled is replaced: `.cancelled`, then `.scheduled` (§4.1). Throws `.notActivated` before
    /// `activate()`, `.pastDate`, `.soundUnreadable`, `.budgetExhausted` or `.backend`, each also emitted as `.failed`.
    public func schedule(_ alarm: Alarm) async throws -> AlarmTicket {
        try await engine.schedule(alarm, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
    }

    /// Silences a ring and removes the alarm with every future occurrence (§6.1): it emits `.cancelled` and its
    /// `events(of:)` streams finish.
    /// Returns at once; the system calls are issued within 50 ms (T-PRF-1). Idempotent.
    public func cancel(_ id: AlarmID) {
        let engine = engine
        Task(priority: .userInitiated) { await engine.cancel(id) }
    }

    /// Cancels every scheduled alarm like `cancel(_:)`: each emits `.cancelled` and its `events(of:)` streams finish.
    /// Returns at once; idempotent, never throws (§6.2).
    public func cancelAll() {
        let engine = engine
        Task(priority: .userInitiated) { await engine.cancelAll() }
    }

    /// Silences the current ring and keeps future occurrences; a one-shot completes.
    /// Every occurrence the engine still holds that is dated up to now and has not fired yet counts as fired first,
    /// `.fired` at its date (I-6). One `.stopped(.host)` then ends what was ringing: rung E's ring, including one still
    /// starting for an occurrence already reported `.fired` (it is silenced and never reported `.ringing`), the
    /// system alarm's ring that an `.alerting` reported, or the occurrences this stop counted. Otherwise no
    /// `.stopped` is emitted: with nothing ringing, or when another path already reported the ring as `.fired` (a late
    /// fire, or a refresh that reported a missed occurrence) while the system still rang it. An occurrence a
    /// refresh already dropped unfired is not counted and may be reported as `.fired` after the `.stopped`. An alarm
    /// scheduled again under the id while the ring is being silenced is a new alarm, which the stop leaves alone.
    /// Returns at once (§6.1); idempotent, never throws (§6.2).
    public func stop(_ id: AlarmID) {
        let engine = engine
        Task(priority: .userInitiated) { await engine.stop(id) }
    }

    /// The registry's ticket for `id`; `nil` when it is not scheduled or `activate()` has not loaded the registry yet.
    public func ticket(_ id: AlarmID) async -> AlarmTicket? { await engine.ticket(id) }

    /// The tickets of every scheduled alarm, from the registry; empty until `activate()` has loaded it.
    public var tickets: [AlarmTicket] {
        get async { await engine.tickets }
    }

    // MARK: Observation

    /// The events of `id` from the moment the subscription reaches the engine (no replay); the id need not be scheduled
    /// yet. Finishes after `.cancelled` or `.completed`, but not after the `.cancelled` of a replacement (§4.1, §6.1).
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

    /// Every alarm's events with its id, from the moment the subscription reaches the engine (no replay); it outlives
    /// every alarm's life. Registry failures arrive as `.failed` under the id `ztron.registry` (Appendix C-10).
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

    /// The probed Silent Mode and Focus state (§7.5), from the moment the subscription reaches the engine (no replay):
    /// a reconciliation emits it when the value changed; a successful `schedule` and `probeAudibility()` always do.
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

    /// Probes Silent Mode and Focus now, emits the value on `audibility` even when unchanged, and returns it (§7.5).
    /// Silent Mode is `.unknown` on the simulator and while rung E holds the audio session (Appendix C-23).
    public func probeAudibility() async -> Audibility { await engine.probeAudibility() }

    // MARK: Permissions and host plumbing

    /// The only call that prompts (§6.3).
    /// In order: notifications (with `.criticalAlert` in `withCriticalAlerts()` mode), AlarmKit on 26+ when the host
    /// declares `NSAlarmKitUsageDescription`, Focus when it declares `NSFocusStatusUsageDescription`.
    public func requestAuthorization() async -> Authorization {
        await engine.requestAuthorization(critical: criticalAlerts)
    }

    /// The current permissions, composed as `requestAuthorization()` composes them but read without prompting (§6.3).
    public var authorization: Authorization {
        get async { await engine.authorization(critical: criticalAlerts) }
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
