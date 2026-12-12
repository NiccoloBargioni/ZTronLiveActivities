#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The single `Engine<SystemServices>` of a process (SPEC §6.1): the one permitted process-wide instance (§2.1),
/// because it fronts Apple's own singletons and must own the notification delegate.
package enum SystemEngine {
    package static let shared = Engine(services: SystemServices())
}
#endif
