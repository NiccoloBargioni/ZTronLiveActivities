import AppIntents
import ZTronLiveActivitiesActivity

/// SPEC Appendix D step 5: the package's App Intents — the Live Activity's Stop button and AlarmKit's stop intent,
/// iOS 17+ — join the app's own. The existential in the declaration is Apple's (`AppIntentsPackage`), the one allowed
/// in this repository's examples (§2.1).
@available(iOS 17.0, *)
struct HostIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [ZTronLiveActivitiesIntents.self] }
}
