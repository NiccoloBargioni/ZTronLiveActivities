#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The system conformance of every seam (SPEC §5.7): the rungs, the presenter, the ringer, the probes, the clock, and
/// the notification delegate object the engine must own (§2.1, §7.1).
package struct SystemServices: AlarmServices {
    package let clock: SystemClockBackend
    package let notifications = NotificationRung()
    package let activities: ActivityKitPresenter
    package let ringer: AudioRinger
    package let probe: SystemAudibilityProbe
    package let time = SystemTimeSource()
    package let storageURL: URL
    package let appGroupURL: URL?
    package let manifest: HostManifest
    /// Installed on `UNUserNotificationCenter.current()` by `AlarmCenter.activate()` unless the center forwards (§7.1).
    package let delegate: NotificationDelegate

    /// `storageURL` is the app container unless a test passes a temporary directory; `center` names the `AlarmCenter`
    /// the delegate answers through, the process-wide one unless a test passes its own; `manifest` replaces what
    /// `bundle` declares, so a test can declare a scheme or drop the App Group.
    package init(bundle: Bundle = .main, manifest: HostManifest? = nil, storageURL: URL? = nil,
                 center: @escaping @Sendable () -> AlarmCenter = { .system }) {
        let manifest = manifest ?? HostManifest(bundle: bundle)
        self.manifest = manifest
        activities = ActivityKitPresenter(manifest: manifest)
        self.storageURL = storageURL ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        clock = SystemClockBackend(storageURL: self.storageURL)
        appGroupURL = manifest.appGroup.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
        ringer = AudioRinger(keepAliveAllowed: manifest.hasAudioBackgroundMode)
        probe = SystemAudibilityProbe(ringer: ringer)
        delegate = NotificationDelegate(center: center)
    }
}

extension HostManifest {
    /// The keys of SPEC Appendix D step 2, read once.
    init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        let modes = info["UIBackgroundModes"] as? [String] ?? []
        self.init(
            supportsLiveActivities: info["NSSupportsLiveActivities"] as? Bool ?? false,
            hasAlarmKitUsageDescription: info["NSAlarmKitUsageDescription"] is String,
            hasFocusUsageDescription: info["NSFocusStatusUsageDescription"] is String,
            hasAudioBackgroundMode: modes.contains("audio"),
            urlScheme: info["ZTronLiveActivitiesURLScheme"] as? String,
            appGroup: info["ZTronLiveActivitiesAppGroup"] as? String
        )
    }
}

/// Composes the Silent Mode and Focus probes (SPEC §7.5) into the `AudibilityProbing` seam; the ringer is what the
/// Silent Mode probe's preconditions read.
package struct SystemAudibilityProbe: AudibilityProbing {
    package let silentMode: SilentModeProbe
    package let focus = FocusProbe()

    package init(ringer: AudioRinger? = nil) {
        silentMode = SilentModeProbe(ringer: ringer)
    }

    package func probe() async -> Audibility {
        Audibility(silentMode: await silentMode.probe(), focus: await focus.probe(), probedAt: Date())
    }

    package func focusAuthorization() async -> Authorization.Status { await focus.authorization() }

    package func requestFocusAuthorization() async -> Authorization.Status { await focus.requestAuthorization() }
}
#endif
