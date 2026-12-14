import Foundation

/// One local notification request as the materializer specifies it (SPEC §5.2, §7.1).
public struct NotificationRequestSpec: Hashable, Sendable {
    /// The trigger kinds the rung uses (§7.1).
    public enum Trigger: Hashable, Sendable {
        /// Exact date (calendar components to the second, not repeating).
        case at(Date)
        /// Weekly on a weekday at hour:minute, repeating.
        case weekly(weekday: Weekday, hour: Int, minute: Int)
        /// Repeating time interval (≥ 60 s, F-11).
        case repeating(every: Span)
    }

    /// `ztron.<id>.<occurrence>.<burst>` (§4.1, D-8); the repeating trigger of D-6 is `ztron.<id>.0.0` and a weekly
    /// trigger's occurrence is its Calendar weekday (Appendix C-11).
    public let identifier: String
    /// When the request fires (§7.1).
    public let trigger: Trigger
    /// The alarm's title.
    public let title: String
    /// The alarm's subtitle (§7.1).
    public let body: String
    /// `ztron.<id>`, shared by every request of the alarm (D-8).
    public let threadIdentifier: String
    /// `nil` = the default sound.
    public let soundFileName: String?
    /// Critical sound and interruption level (rung C).
    public let critical: Bool
    /// `ztron.id`, `ztron.occurrence` and `ztron.burst`: the identifier's parts as strings (§7.1).
    public let userInfo: [String: String]

    package init(identifier: String, trigger: Trigger, title: String, body: String, threadIdentifier: String,
                soundFileName: String?, critical: Bool, userInfo: [String: String]) {
        self.identifier = identifier
        self.trigger = trigger
        self.title = title
        self.body = body
        self.threadIdentifier = threadIdentifier
        self.soundFileName = soundFileName
        self.critical = critical
        self.userInfo = userInfo
    }
}

/// Rungs C and D: the local notification center (SPEC §5.2).
public protocol NotificationScheduling: Sendable {
    /// `notifications`, `timeSensitive` and `criticalAlerts` filled; the other fields `.unavailable`.
    func authorization() async -> Authorization
    /// May prompt for alerts and sounds, plus Critical Alerts only when `critical` (`withCriticalAlerts()` mode);
    /// returns the fields `authorization()` fills (§6.3 step 1).
    func requestAuthorization(critical: Bool) async -> Authorization
    /// Adds one pending request per spec; throws when the system refuses one.
    func add(_ requests: [NotificationRequestSpec]) async throws
    /// Synchronous dispatch; removes pending and delivered.
    func remove(identifiers: [String])
    /// The identifiers of the requests pending now, which may include the host's; re-materialisation plans against
    /// them (§4.6 step 3).
    func pendingIdentifiers() async -> [String]
    /// The identifiers and delivery dates of the delivered notifications, which may include the host's; discovery
    /// turns a delivered `ztron.<id>.<n>.0` into one `.fired` (§4.6 step 2, I-6).
    func deliveredIdentifiers() async -> [(identifier: String, date: Date)]
    /// `ZTRON_ALARM` with the `ZTRON_STOP` background action.
    func registerCategories()
}
