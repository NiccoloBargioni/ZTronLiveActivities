#if os(iOS)
import SwiftUI
import Testing
@testable import ZTronLiveActivitiesWidget

// P5 adds T-WDG-1 … T-WDG-3 (SPEC §13.2); the P0 shell only proves the module links on the simulator legs.
@Suite struct WidgetModuleLinks {
    @Test func presentationChains() {
        let presentation = CountdownPresentation().accented(.red).hidingArtwork()
        #expect(presentation.keylineTint == .red)
    }
}
#endif
