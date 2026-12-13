#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Calls `action` on the main actor for every event of `id` (SPEC §9.2), subscribed in a `.task(id:)` to
    /// `events(of:)`; that stream finishes after `.cancelled` or `.completed`, and the modifier subscribes again so the
    /// id's next life is observed too. Also observes the scene phase (reconcile + probe once per activation).
    public func onAlarmEvent(_ id: AlarmID, perform action: @escaping @MainActor (AlarmEvent) -> Void) -> some View {
        modifier(AlarmEventModifier(id: id, action: action))
    }

    /// Calls `action` on the main actor for every event of every alarm (SPEC §9.2), subscribed in a `.task` to
    /// `events`. Also observes the scene phase (reconcile + probe once per activation).
    public func onAlarmEvents(perform action: @escaping @MainActor (AlarmID, AlarmEvent) -> Void) -> some View {
        modifier(AlarmEventsModifier(action: action))
    }
}

struct AlarmEventModifier: ViewModifier {
    let id: AlarmID
    let action: @MainActor (AlarmEvent) -> Void
    @Environment(\.alarmCenter) private var center

    func body(content: Content) -> some View {
        content.observingScene().task(id: id) {
            while !Task.isCancelled {
                for await event in center.events(of: id) { action(event) }
                await Task.yield()
            }
        }
    }
}

struct AlarmEventsModifier: ViewModifier {
    let action: @MainActor (AlarmID, AlarmEvent) -> Void
    @Environment(\.alarmCenter) private var center

    func body(content: Content) -> some View {
        content.observingScene().task {
            for await (id, event) in center.events { action(id, event) }
        }
    }
}
#endif
