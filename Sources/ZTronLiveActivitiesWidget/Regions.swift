#if os(iOS)
import SwiftUI
import WidgetKit
import ZTronLiveActivitiesActivity

/// Assembles the Dynamic Island from a presentation (SPEC §8.4): four expanded regions, compact leading/trailing,
/// minimal, the keyline tint and the 16.x deep link. No hardware is probed; the system decides where it shows.
package enum Regions {
    @available(iOS 16.2, *)
    package static func island<Presentation: ActivityPresentation>(_ presentation: Presentation,
                                                                    _ snapshot: ActivitySnapshot) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) { presentation.expandedLeading(snapshot) }
            DynamicIslandExpandedRegion(.trailing) { presentation.expandedTrailing(snapshot) }
            DynamicIslandExpandedRegion(.center) { presentation.expandedCenter(snapshot) }
            DynamicIslandExpandedRegion(.bottom) { presentation.expandedBottom(snapshot) }
        } compactLeading: {
            presentation.compactLeading(snapshot)
        } compactTrailing: {
            presentation.compactTrailing(snapshot)
        } minimal: {
            presentation.minimal(snapshot)
        }
        .keylineTint(presentation.keylineTint)
        .widgetURL(snapshot.stopURL)
    }
}
#endif
