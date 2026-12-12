#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Calls `action` on the main actor for every event of `id` (SPEC §9.2). P7.
    public func onAlarmEvent(_ id: AlarmID, perform action: @escaping @MainActor (AlarmEvent) -> Void) -> some View {
        self
    }

    /// Calls `action` on the main actor for every event of every alarm (SPEC §9.2). P7.
    public func onAlarmEvents(perform action: @escaping @MainActor (AlarmID, AlarmEvent) -> Void) -> some View {
        self
    }
}
#endif
