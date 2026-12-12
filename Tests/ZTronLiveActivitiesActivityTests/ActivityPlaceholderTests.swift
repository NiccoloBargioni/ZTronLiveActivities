#if os(iOS)
import Testing
@testable import ZTronLiveActivitiesActivity

// P5 adds T-ACT-1 … T-ACT-4 (SPEC §13.2); the P0 shell only proves the module links on the simulator legs.
@Suite struct ActivityModuleLinks {
    @Test func moduleCompiles() {
        #expect(ArtworkStore.maximumPixels == 512)
    }
}
#endif
