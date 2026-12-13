#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The single `Engine<SystemServices>` of a process (SPEC §6.1): the one permitted process-wide instance (§2.1),
/// because it fronts Apple's own singletons and must own the notification delegate. `services` is the value the engine
/// was built over, so `AlarmCenter.system` reaches the delegate object the engine owns (§7.1).
package enum SystemEngine {
    package static let services = SystemServices()
    package static let shared = Engine(services: services)
}
#endif
