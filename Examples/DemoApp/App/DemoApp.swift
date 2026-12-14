import SwiftUI
import ZTronLiveActivities

/// The demo host (SPEC Appendix D step 1). `activate()` runs in `App.init`, before the app finishes launching, so a cold
/// start from a notification's Stop action reaches the package's notification delegate; it never prompts. The root
/// scene hands the 16.x Stop link (`ztrondemo://ztron-alarm/stop/<id>`) to the center.
@main
struct DemoApp: App {
    init() {
        AlarmCenter.system.activate()
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .onOpenURL { _ = AlarmCenter.system.handle($0) }
        }
    }
}
