#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The system conformance of every seam (SPEC §5.7): the rungs, the presenter, the ringer, the probes, the clock.
package struct SystemServices: AlarmServices {
    package let clock = SystemClockBackend()
    package let notifications = NotificationRung()
    package let activities = ActivityKitPresenter()
    package let ringer = AudioRinger()
    package let probe = SystemAudibilityProbe()
    package let time = SystemTimeSource()
    package let storageURL: URL
    package let appGroupURL: URL?
    package let manifest: HostManifest

    package init(bundle: Bundle = .main) {
        let manifest = HostManifest(bundle: bundle)
        self.manifest = manifest
        storageURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        appGroupURL = manifest.appGroup.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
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

/// Composes the Silent Mode and Focus probes (SPEC §7.5) into the `AudibilityProbing` seam.
package struct SystemAudibilityProbe: AudibilityProbing {
    package let silentMode = SilentModeProbe()
    package let focus = FocusProbe()

    package init() {}

    package func probe() async -> Audibility {
        Audibility(silentMode: await silentMode.probe(), focus: await focus.probe(), probedAt: Date())
    }

    package func focusAuthorization() async -> Authorization.Status { await focus.authorization() }

    package func requestFocusAuthorization() async -> Authorization.Status { await focus.requestAuthorization() }
}
#endif
