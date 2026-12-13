#if os(iOS)
import Foundation
import Intents
import ZTronLiveActivitiesCore

/// The Focus probe over `INFocusStatusCenter` (SPEC §7.5, F-13): `.authorized` reads `focusStatus.isFocused`
/// (`true` → `.active`, `false` → `.inactive`, `nil` → `.unknown`); any other authorization is `.notAuthorized`.
/// The host needs the Communication Notifications capability and `NSFocusStatusUsageDescription` for the status to
/// become `.authorized`; the engine requests it only when the manifest declares the key (§6.3).
package struct FocusProbe: Sendable {
    package init() {}

    package func probe() async -> Audibility.Focus {
        let center = INFocusStatusCenter.default
        guard center.authorizationStatus == .authorized else { return .notAuthorized }
        return Self.focus(center.authorizationStatus, isFocused: center.focusStatus.isFocused)
    }

    /// The current status without prompting.
    package func authorization() async -> Authorization.Status {
        Self.status(INFocusStatusCenter.default.authorizationStatus)
    }

    /// `INFocusStatusCenter.requestAuthorization` (§6.3 step 3): the one prompting call of this probe.
    package func requestAuthorization() async -> Authorization.Status {
        Self.status(await INFocusStatusCenter.default.requestAuthorization())
    }

    /// The §7.5 mapping as a pure function.
    package static func focus(_ status: INFocusStatusAuthorizationStatus, isFocused: Bool?) -> Audibility.Focus {
        guard status == .authorized else { return .notAuthorized }
        switch isFocused {
        case true?: return .active
        case false?: return .inactive
        case nil: return .unknown
        }
    }

    /// `notDetermined` / `denied` / `authorized` as the package's statuses. `restricted` (parental controls or a
    /// managed device: the user cannot grant it) reads as `.unavailable`, the status of a capability the host cannot
    /// obtain, not as `.denied`, which the user could revisit in Settings (Appendix C-23).
    package static func status(_ status: INFocusStatusAuthorizationStatus) -> Authorization.Status {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .unavailable
        case .denied: return .denied
        case .authorized: return .authorized
        @unknown default: return .unavailable
        }
    }
}
#endif
