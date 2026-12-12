#if os(iOS)
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

// P4 adds T-SYS-1 … T-SYS-8 (SPEC §13.2); the P0 shell only proves the module links on the simulator legs.
@Suite struct AppModuleLinks {
    @Test func centerModesAreCopies() {
        let plain = AlarmCenter.system
        let critical = plain.withCriticalAlerts()
        #expect(critical.criticalAlerts)
        #expect(plain.criticalAlerts == false)
        #expect(SilentModeProbe.onThreshold < SilentModeProbe.offThreshold)
    }
}
#endif
