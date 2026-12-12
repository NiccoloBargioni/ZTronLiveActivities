#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesActivity

/// The default presentation (SPEC §8.2): artwork, title, countdown, progress and Stop. P5 lays it out; the P0 shell
/// shows titles so the widgets compile.
public struct CountdownPresentation: ActivityPresentation {
    private(set) var accent: Color = .orange
    private(set) var showsArtwork = true
    private(set) var showsSubtitle = true

    public init() {}

    /// The tint of the countdown, progress and keyline; default `.orange`.
    public func accented(_ color: Color) -> CountdownPresentation { with { $0.accent = color } }

    public func hidingArtwork() -> CountdownPresentation { with { $0.showsArtwork = false } }

    public func hidingSubtitle() -> CountdownPresentation { with { $0.showsSubtitle = false } }

    public var keylineTint: Color? { accent }

    public func lockScreen(_ snapshot: ActivitySnapshot) -> some View { Text(snapshot.title) }
    public func expandedLeading(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    public func expandedTrailing(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    public func expandedCenter(_ snapshot: ActivitySnapshot) -> some View { Text(snapshot.title) }
    public func expandedBottom(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    public func compactLeading(_ snapshot: ActivitySnapshot) -> some View { Image(systemName: "timer") }
    public func compactTrailing(_ snapshot: ActivitySnapshot) -> some View { Text(snapshot.title) }
    public func minimal(_ snapshot: ActivitySnapshot) -> some View { Image(systemName: "timer") }

    private func with(_ change: (inout CountdownPresentation) -> Void) -> CountdownPresentation {
        var copy = self
        change(&copy)
        return copy
    }
}
#endif
