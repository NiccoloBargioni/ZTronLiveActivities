#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesActivity

/// The host-facing boundary for Live Activity views (SPEC §8.2): every region is an associated view type, nothing is
/// erased. `init()` exists because WidgetKit's `Widget` requires one (Appendix C-2).
public protocol ActivityPresentation: Sendable {
    associatedtype LockScreen: View
    associatedtype ExpandedLeading: View
    associatedtype ExpandedTrailing: View
    associatedtype ExpandedCenter: View
    associatedtype ExpandedBottom: View
    associatedtype CompactLeading: View
    associatedtype CompactTrailing: View
    associatedtype Minimal: View

    /// The default configuration of this presentation.
    init()

    @ViewBuilder func lockScreen(_ snapshot: ActivitySnapshot) -> LockScreen
    @ViewBuilder func expandedLeading(_ snapshot: ActivitySnapshot) -> ExpandedLeading
    @ViewBuilder func expandedTrailing(_ snapshot: ActivitySnapshot) -> ExpandedTrailing
    @ViewBuilder func expandedCenter(_ snapshot: ActivitySnapshot) -> ExpandedCenter
    @ViewBuilder func expandedBottom(_ snapshot: ActivitySnapshot) -> ExpandedBottom
    @ViewBuilder func compactLeading(_ snapshot: ActivitySnapshot) -> CompactLeading
    @ViewBuilder func compactTrailing(_ snapshot: ActivitySnapshot) -> CompactTrailing
    @ViewBuilder func minimal(_ snapshot: ActivitySnapshot) -> Minimal

    /// The Dynamic Island keyline tint; `nil` (the default) leaves the system's.
    var keylineTint: Color? { get }
}

extension ActivityPresentation {
    public var keylineTint: Color? { nil }
}
#endif
