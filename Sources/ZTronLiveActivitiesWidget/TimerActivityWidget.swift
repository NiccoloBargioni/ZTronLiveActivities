#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit
import ZTronLiveActivitiesActivity

/// The widget that renders the package's Live Activity (SPEC §8.3); list it in the host's `WidgetBundle`.
@available(iOS 16.2, *)
public struct ZTronTimerActivity<Presentation: ActivityPresentation>: Widget {
    private let presentation: Presentation

    /// The presentation's default configuration (WidgetKit's `Widget` requires `init()`, Appendix C-2).
    public init() {
        presentation = Presentation()
    }

    public init(_ presentation: Presentation) {
        self.presentation = presentation
    }

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivityAttributes.self) { context in
            presentation.lockScreen(ActivitySnapshot(context))
        } dynamicIsland: { context in
            Regions.island(presentation, ActivitySnapshot(context))
        }
    }
}
#endif
