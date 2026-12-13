#if os(iOS)
import AppIntents

/// The package's App Intents, for the host's `AppIntentsPackage.includedPackages` (SPEC §8.5, Appendix D step 5).
@available(iOS 17.0, *)
public struct ZTronLiveActivitiesIntents: AppIntentsPackage, Sendable {}
#endif
