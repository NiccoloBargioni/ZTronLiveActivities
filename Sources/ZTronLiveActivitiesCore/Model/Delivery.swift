import Foundation

/// The mechanisms of the delivery ladder, ascending by guarantee (SPEC §4.5).
public enum DeliveryRung: Int, Hashable, Sendable, Codable, Comparable {
    /// E: only the in-process ringer; nothing survives termination.
    case inProcessOnly = 0
    /// D: a time-sensitive local notification.
    case notification
    /// C: a critical local notification (host entitlement).
    case criticalNotification
    /// B: the private Clock backend (iOS ≤ 16.4, opt-in build).
    case privateClock
    /// A: AlarmKit (iOS 26+).
    case alarmKit

    /// Compares raw values: the greater rung gives the stronger guarantee (E < D < C < B < A).
    public static func < (lhs: DeliveryRung, rhs: DeliveryRung) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What the platform guarantees for a scheduled alarm (SPEC §4.2, D-3).
public struct Delivery: Hashable, Sendable, Codable {
    /// The mechanism the alarm is scheduled on (§4.5): the rung whose system objects exist for it (I-7).
    public let rung: DeliveryRung
    /// False only for `.inProcessOnly`.
    public let survivesTermination: Bool
    /// Guaranteed by the rung while the app is dead.
    public let breaksThroughSilentMode: Bool
    /// Guaranteed by the rung while the app is dead: true on A, B and C; on D only when
    /// `Authorization.timeSensitive` is `.authorized` (D-3).
    public let breaksThroughFocus: Bool
    /// False when the rung can only play the system sound in the background (§4.4).
    public let customSoundInBackground: Bool
    /// False on `.alarmKit` and `.privateClock` (F-18).
    public let timeoutEnforced: Bool
    /// `.seconds(1)`, or `.minutes(1)` on `.privateClock` (§7.6).
    public let precision: Span
    /// Notifications materialised per ring on C/D; 1 for chimes; 0 on A, B and E.
    public let burstCount: Int
    /// How many future occurrences hold a system slot right now.
    public let materializedOccurrences: Int

    package init(rung: DeliveryRung, survivesTermination: Bool, breaksThroughSilentMode: Bool, breaksThroughFocus: Bool,
                customSoundInBackground: Bool, timeoutEnforced: Bool, precision: Span, burstCount: Int,
                materializedOccurrences: Int) {
        self.rung = rung
        self.survivesTermination = survivesTermination
        self.breaksThroughSilentMode = breaksThroughSilentMode
        self.breaksThroughFocus = breaksThroughFocus
        self.customSoundInBackground = customSoundInBackground
        self.timeoutEnforced = timeoutEnforced
        self.precision = precision
        self.burstCount = burstCount
        self.materializedOccurrences = materializedOccurrences
    }
}

/// The result of the Silent Mode and Focus probes (SPEC §4.2, §7.5). `.unknown` is a valid answer.
public struct Audibility: Hashable, Sendable {
    /// Silent Mode (the ringer switch or the Action Button) as the probe measured it (§7.5).
    public enum SilentMode: Hashable, Sendable {
        /// Silent Mode is on: ordinary notifications play no sound (`notificationsAreAudible == false`).
        case on
        /// Silent Mode is off.
        case off
        /// The probe could not tell: it did not play, or the timing fell between its thresholds (§7.5).
        case unknown
    }
    /// The Focus status as `INFocusStatusCenter` reports it (§7.5, F-13).
    public enum Focus: Hashable, Sendable {
        /// A Focus is on (`isFocused == true`).
        case active
        /// No Focus is on (`isFocused == false`).
        case inactive
        /// Reading is authorized but the system gives no answer (`isFocused == nil`).
        case unknown
        /// The app is not authorized to read the Focus status (F-13).
        case notAuthorized
    }

    /// The Silent Mode reading.
    public let silentMode: SilentMode
    /// The Focus reading.
    public let focus: Focus
    /// When the reading was taken.
    public let probedAt: Date

    package init(silentMode: SilentMode, focus: Focus, probedAt: Date) {
        self.silentMode = silentMode
        self.focus = focus
        self.probedAt = probedAt
    }

    /// False only when Silent Mode is known to be on.
    public var notificationsAreAudible: Bool { silentMode != .on }
}

/// The permissions and capabilities the ladder reads (SPEC §4.2, §6.3).
public struct Authorization: Hashable, Sendable {
    /// A permission or capability state, mapped from each framework's own status (§6.3).
    public enum Status: Hashable, Sendable {
        /// Not asked yet; counts as not eligible, and `schedule` never asks (D-4).
        case notDetermined
        /// The user declined.
        case denied
        /// Granted.
        case authorized
        /// Provisional or ephemeral notification authorization: enough for rung D, not for C (D-1).
        case provisional
        /// Restricted by the system: the user cannot grant it. No v1 service reports it; a restricted Focus permission
        /// reads `.unavailable` (Appendix C-23).
        case restricted
        /// Not offered here: the OS version, the host's keys or entitlements or the center's mode rule it out, or the
        /// system restricts it (Focus, Appendix C-23).
        case unavailable
    }

    /// Alert + sound.
    public let notifications: Status
    /// `.unavailable` when the host lacks the Time Sensitive Notifications capability.
    public let timeSensitive: Status
    /// `.unavailable` when the host lacks the Critical Alerts entitlement or the center is not in `withCriticalAlerts()` mode.
    public let criticalAlerts: Status
    /// AlarmKit; `.unavailable` below iOS 26 or without `NSAlarmKitUsageDescription`.
    public let alarms: Status
    /// `.unavailable` below iOS 16.2 or without `NSSupportsLiveActivities`.
    public let liveActivities: Status
    /// `INFocusStatusCenter`.
    public let focusStatus: Status

    package init(notifications: Status, timeSensitive: Status, criticalAlerts: Status, alarms: Status,
                liveActivities: Status, focusStatus: Status) {
        self.notifications = notifications
        self.timeSensitive = timeSensitive
        self.criticalAlerts = criticalAlerts
        self.alarms = alarms
        self.liveActivities = liveActivities
        self.focusStatus = focusStatus
    }

    /// Everything unavailable: the value before any service answered.
    package static let unavailable = Authorization(notifications: .unavailable, timeSensitive: .unavailable,
                                                  criticalAlerts: .unavailable, alarms: .unavailable,
                                                  liveActivities: .unavailable, focusStatus: .unavailable)

    /// The rung an alarm-grade one-shot would get now (D-1); the private rung is reported through tickets only.
    public var bestRung: DeliveryRung {
        if alarms == .authorized { return .alarmKit }
        if notifications == .authorized && criticalAlerts == .authorized { return .criticalNotification }
        if notifications == .authorized || notifications == .provisional { return .notification }
        return .inProcessOnly
    }
}
