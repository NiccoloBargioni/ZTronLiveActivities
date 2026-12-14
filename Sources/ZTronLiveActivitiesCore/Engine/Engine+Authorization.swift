import Foundation

/// Permissions (SPEC §6.3): the composition of the four seams into one `Authorization`.
extension Engine {
    /// The current permissions without prompting: notifications, time-sensitive and critical from the notification
    /// center; AlarmKit only when the clock backend is rung A and the host declares `NSAlarmKitUsageDescription`;
    /// Live Activities from the presenter; Focus from the probe.
    package func authorization() async -> Authorization {
        let notifications = await services.notifications.authorization()
        let alarms: Authorization.Status = await alarmKitRequestable() ? await services.clock.authorization() : .unavailable
        return Authorization(notifications: notifications.notifications, timeSensitive: notifications.timeSensitive,
                             criticalAlerts: notifications.criticalAlerts, alarms: alarms,
                             liveActivities: await services.activities.enabled(),
                             focusStatus: await services.probe.focusAuthorization())
    }

    /// The permissions a center reports without prompting: `authorization()` with `criticalAlerts` read as
    /// `.unavailable` outside `withCriticalAlerts()` mode (`critical` false), as §6.3 composes it.
    package func authorization(critical: Bool) async -> Authorization {
        await authorization().inMode(critical: critical)
    }

    /// The only prompting call, in the §6.3 order: (1) notifications (`.criticalAlert` only in `critical` mode),
    /// (2) AlarmKit when rung A exists and the usage description is declared, (3) Focus when its usage description is
    /// declared. Returns the resulting `Authorization`, `criticalAlerts` `.unavailable` outside `critical` mode.
    package func requestAuthorization(critical: Bool) async -> Authorization {
        let notifications = await services.notifications.requestAuthorization(critical: critical)
        let alarms: Authorization.Status = await alarmKitRequestable() ? await services.clock.requestAuthorization() : .unavailable
        let focus: Authorization.Status = services.manifest.hasFocusUsageDescription
            ? await services.probe.requestFocusAuthorization()
            : await services.probe.focusAuthorization()
        let composed = Authorization(notifications: notifications.notifications, timeSensitive: notifications.timeSensitive,
                                     criticalAlerts: notifications.criticalAlerts, alarms: alarms,
                                     liveActivities: await services.activities.enabled(), focusStatus: focus)
        return composed.inMode(critical: critical)
    }

    /// Rung A exists in this process and the host declared `NSAlarmKitUsageDescription`.
    func alarmKitRequestable() async -> Bool {
        await services.clock.rung == .alarmKit && services.manifest.hasAlarmKitUsageDescription
    }
}

extension Authorization {
    /// This value as a center in `critical` mode reports it: outside `withCriticalAlerts()` mode critical alerts read
    /// `.unavailable` whatever the system setting (§6.3), so `bestRung` never names C there. The ladder reads the
    /// system value and the alarm's own mode flag instead (D-1).
    func inMode(critical: Bool) -> Authorization {
        guard !critical else { return self }
        return Authorization(notifications: notifications, timeSensitive: timeSensitive, criticalAlerts: .unavailable,
                             alarms: alarms, liveActivities: liveActivities, focusStatus: focusStatus)
    }
}
