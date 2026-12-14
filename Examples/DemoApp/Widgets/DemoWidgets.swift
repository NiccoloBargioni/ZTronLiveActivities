import SwiftUI
import WidgetKit
import ZTronLiveActivitiesWidget

/// The widget extension (SPEC Appendix D step 4, deployment 16.2): the package's Live Activity for its own alarms with
/// the default presentation, and from iOS 26 the system's AlarmKit activity with the demo's own `MinimalPresentation`
/// (R-10). `if #available` is legal in a widget bundle since 16.1 (F-8).
@main
struct DemoWidgets: WidgetBundle {
    var body: some Widget {
        ZTronTimerActivity(CountdownPresentation().accented(.orange))
        if #available(iOS 26, *) {
            ZTronAlarmKitActivity(MinimalPresentation())
        }
    }
}
