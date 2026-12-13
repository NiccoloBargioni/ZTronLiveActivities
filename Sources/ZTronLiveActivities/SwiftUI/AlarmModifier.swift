#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

extension View {
    /// Keeps `isActive` and the registry in step (SPEC §9.2): on appear `isActive` becomes whether `alarm.id` is
    /// scheduled; `false → true` schedules (a failure puts it back to `false`, the engine emits `.failed` on the id's
    /// stream); `true → false` cancels; a changed `alarm` while active re-schedules (replace, §4.1); `.cancelled` and
    /// `.completed` clear the binding, `.scheduled` sets it. Disappearing never cancels (R-07). The modifier also
    /// observes the scene phase (§9.2: reconcile + probe once per activation).
    public func alarm(_ alarm: Alarm, isActive: Binding<Bool>) -> some View {
        modifier(AlarmModifier(alarm: alarm, isActive: isActive))
    }
}

/// `.alarm(_:isActive:)`: the SwiftUI side of `AlarmBindingDriver` (Appendix C-24). The binding and the alarm value
/// form the id of one `.task`, so every change of either runs a transition; a second `.task` follows the id's events.
struct AlarmModifier: ViewModifier {
    let alarm: Alarm
    @Binding var isActive: Bool
    @Environment(\.alarmCenter) private var center
    @State private var driver = AlarmBindingDriver()

    private struct Wanted: Hashable {
        let isActive: Bool
        let alarm: Alarm
    }

    func body(content: Content) -> some View {
        content
            .observingScene()
            .task(id: Wanted(isActive: isActive, alarm: alarm)) { await react() }
            .task(id: alarm.id) { await observe() }
            .onDisappear { _ = driver.disappear() }
    }

    /// The registry's answer first (the truth, not a cached belief), then the driver's transition.
    @MainActor private func react() async {
        let scheduled = await center.ticket(alarm.id) != nil
        guard driver.appeared else {
            write(driver.appear(scheduled: scheduled, alarm: alarm))
            return
        }
        switch driver.transition(wanted: isActive, alarm: alarm, scheduled: scheduled) {
        case .none:
            return
        case .cancel:
            center.cancel(alarm.id)
        case .schedule, .reschedule:
            do {
                _ = try await center.schedule(alarm)
            } catch {
                write(driver.failed())
            }
        }
    }

    /// The id's events, from the global stream so a cancelled id keeps being observed into its next life.
    @MainActor private func observe() async {
        for await (id, event) in center.events where id == alarm.id {
            if let value = driver.observe(event) { write(value) }
        }
    }

    @MainActor private func write(_ value: Bool) {
        if isActive != value { isActive = value }
    }
}
#endif
