#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesActivity

/// The host-facing boundary for Live Activity views (SPEC §8.2): every region is an associated view type, nothing is
/// erased. `init()` exists because WidgetKit's `Widget` requires one (Appendix C-2).
/// Every view is built from the current `ActivitySnapshot`; an `EmptyView` Dynamic Island region is a legal absent one
/// (§8.4).
public protocol ActivityPresentation: Sendable {
    /// The view type `lockScreen(_:)` returns.
    associatedtype LockScreen: View
    /// The view type `expandedLeading(_:)` returns.
    associatedtype ExpandedLeading: View
    /// The view type `expandedTrailing(_:)` returns.
    associatedtype ExpandedTrailing: View
    /// The view type `expandedCenter(_:)` returns.
    associatedtype ExpandedCenter: View
    /// The view type `expandedBottom(_:)` returns.
    associatedtype ExpandedBottom: View
    /// The view type `compactLeading(_:)` returns.
    associatedtype CompactLeading: View
    /// The view type `compactTrailing(_:)` returns.
    associatedtype CompactTrailing: View
    /// The view type `minimal(_:)` returns.
    associatedtype Minimal: View

    /// The default configuration of this presentation.
    init()

    /// The Lock Screen view for `snapshot`; devices without a Dynamic Island show only this one (§8.4).
    @ViewBuilder func lockScreen(_ snapshot: ActivitySnapshot) -> LockScreen
    /// The leading region of the expanded Dynamic Island for `snapshot`.
    @ViewBuilder func expandedLeading(_ snapshot: ActivitySnapshot) -> ExpandedLeading
    /// The trailing region of the expanded Dynamic Island for `snapshot`.
    @ViewBuilder func expandedTrailing(_ snapshot: ActivitySnapshot) -> ExpandedTrailing
    /// The center region of the expanded Dynamic Island for `snapshot`.
    @ViewBuilder func expandedCenter(_ snapshot: ActivitySnapshot) -> ExpandedCenter
    /// The bottom region of the expanded Dynamic Island for `snapshot`.
    @ViewBuilder func expandedBottom(_ snapshot: ActivitySnapshot) -> ExpandedBottom
    /// The leading side of the compact Dynamic Island for `snapshot`.
    @ViewBuilder func compactLeading(_ snapshot: ActivitySnapshot) -> CompactLeading
    /// The trailing side of the compact Dynamic Island for `snapshot`.
    @ViewBuilder func compactTrailing(_ snapshot: ActivitySnapshot) -> CompactTrailing
    /// The minimal Dynamic Island view for `snapshot`.
    @ViewBuilder func minimal(_ snapshot: ActivitySnapshot) -> Minimal

    /// The Dynamic Island keyline tint; `nil` (the default) leaves the system's.
    var keylineTint: Color? { get }
}

extension ActivityPresentation {
    /// `nil`: the Dynamic Island keeps the system's keyline tint.
    public var keylineTint: Color? { nil }
}
#endif
