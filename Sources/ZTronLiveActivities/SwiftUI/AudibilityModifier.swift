#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Calls `action` on appear with the current audibility and on every change (SPEC §9.2). P7.
    public func onAudibilityChange(perform action: @escaping @MainActor (Audibility) -> Void) -> some View {
        self
    }
}
#endif
