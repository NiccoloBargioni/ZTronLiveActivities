#if os(iOS)
import Foundation
import Intents
import ZTronLiveActivitiesCore

/// The Focus probe over `INFocusStatusCenter` (SPEC §7.5). P7.
package struct FocusProbe: Sendable {
    package init() {}

    package func probe() async -> Audibility.Focus { .notAuthorized }

    package func authorization() async -> Authorization.Status { .unavailable }

    package func requestAuthorization() async -> Authorization.Status { .unavailable }
}
#endif
