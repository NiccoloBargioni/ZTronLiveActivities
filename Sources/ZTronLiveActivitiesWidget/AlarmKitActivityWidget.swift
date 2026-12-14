#if os(iOS)
import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit
import ZTronLiveActivitiesActivity

/// The widget that renders AlarmKit's system-driven countdown activity (SPEC §8.3, D-9); list it under
/// `if #available(iOS 26, *)` in the host's `WidgetBundle` (F-8).
@available(iOS 26.0, *)
public struct ZTronAlarmKitActivity<Presentation: ActivityPresentation>: Widget {
    private let presentation: Presentation

    /// The presentation's default configuration (WidgetKit's `Widget` requires `init()`, Appendix C-2).
    public init() {
        presentation = Presentation()
    }

    /// Renders AlarmKit's activities with `presentation`; the documented entry point (§8.3, Appendix C-2).
    public init(_ presentation: Presentation) {
        self.presentation = presentation
    }

    /// An `ActivityConfiguration` for `AlarmAttributes<ZTronAlarmMetadata>`: the presentation's lock screen and its
    /// Dynamic Island with `keylineTint` (§8.4), each from the context's snapshot, which carries no `stopURL`.
    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<ZTronAlarmMetadata>.self) { context in
            presentation.lockScreen(ActivitySnapshot(context))
        } dynamicIsland: { context in
            Regions.island(presentation, ActivitySnapshot(context))
        }
    }
}
#endif
