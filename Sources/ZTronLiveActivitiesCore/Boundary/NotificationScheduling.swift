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

    public let identifier: String
    public let trigger: Trigger
    public let title: String
    public let body: String
    public let threadIdentifier: String
    /// `nil` = the default sound.
    public let soundFileName: String?
    /// Critical sound and interruption level (rung C).
    public let critical: Bool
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
    func requestAuthorization(critical: Bool) async -> Authorization
    func add(_ requests: [NotificationRequestSpec]) async throws
    /// Synchronous dispatch; removes pending and delivered.
    func remove(identifiers: [String])
    func pendingIdentifiers() async -> [String]
    func deliveredIdentifiers() async -> [(identifier: String, date: Date)]
    /// `ZTRON_ALARM` with the `ZTRON_STOP` background action.
    func registerCategories()
}
