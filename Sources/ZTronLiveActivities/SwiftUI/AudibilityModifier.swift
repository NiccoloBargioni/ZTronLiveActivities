#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Calls `action` on the main actor on appear with the current audibility (a fresh probe) and then on every
    /// emission of `audibility` (SPEC §9.2, §7.5). Also observes the scene phase (reconcile + probe once per activation).
    public func onAudibilityChange(perform action: @escaping @MainActor (Audibility) -> Void) -> some View {
        modifier(AudibilityModifier(action: action))
    }
}

struct AudibilityModifier: ViewModifier {
    let action: @MainActor (Audibility) -> Void
    @Environment(\.alarmCenter) private var center

    func body(content: Content) -> some View {
        content.observingScene().task {
            // Subscribe first so no emission is missed; the forced probe of appear also reaches the stream when the
            // subscription lands before it, and is then delivered once (the stream's copy is the same value).
            let stream = center.audibility
            var last = await center.probeAudibility()
            action(last)
            for await value in stream where value != last {
                last = value
                action(value)
            }
        }
    }
}
#endif
