#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The opt-in silent loop that keeps the app alive within two hours of a fire (SPEC §6.4). P4.
package enum KeepAlive {
    /// Keep-alive starts only when the soonest fire is within this horizon.
    package static let horizon: Span = .hours(2)
}
#endif
