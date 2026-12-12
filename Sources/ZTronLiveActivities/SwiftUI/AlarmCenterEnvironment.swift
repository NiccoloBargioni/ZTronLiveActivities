#if os(iOS)
import SwiftUI

private struct AlarmCenterKey: EnvironmentKey {
    static let defaultValue = AlarmCenter.system
}

extension EnvironmentValues {
    /// The center the §9 modifiers use; default `.system`.
    public var alarmCenter: AlarmCenter {
        get { self[AlarmCenterKey.self] }
        set { self[AlarmCenterKey.self] = newValue }
    }
}

extension View {
    /// Injects a configured center (for example `.system.withCriticalAlerts()`) for the modifiers below.
    public func alarmCenter(_ center: AlarmCenter) -> some View {
        environment(\.alarmCenter, center)
    }
}
#endif
