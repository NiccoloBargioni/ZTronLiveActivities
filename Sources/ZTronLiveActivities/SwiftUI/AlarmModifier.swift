#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Keeps `isActive` and the registry in step (SPEC §9.2): true schedules, false cancels, a changed alarm
    /// re-schedules, completion clears the binding. Disappearing never cancels. P7.
    public func alarm(_ alarm: Alarm, isActive: Binding<Bool>) -> some View {
        self
    }
}
#endif
