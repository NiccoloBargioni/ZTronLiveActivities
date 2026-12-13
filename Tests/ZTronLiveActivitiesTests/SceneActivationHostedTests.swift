#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-UI-3 (SPEC §9.2, Appendix C-21) against the real engine inside the test host: five concurrent scene activations
/// are one reconciliation (one probe, one `audibility` emission, §7.5), a later one is another; the engine-side proof
/// with fakes is `SceneActivationTests` in the Core bundle, the end-to-end one `ModifiersUITests`.
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SceneActivationHostedTests {
    @Test func concurrentActivationsProbeOnce() async throws {
        try await withSystemHarness { h in
            var values = await h.engine.audibility().makeAsyncIterator()
            await h.engine.setForeground(false)
            await withTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 5 { group.addTask { await h.engine.sceneDidActivate() } }
            }
            let first = try #require(await values.next())
            #expect(first.silentMode == .unknown && first.focus == .notAuthorized)
            // Nothing else was emitted: the next value is the forced probe that follows.
            let forced = await h.engine.probeAudibility()
            #expect(await values.next() == forced)
            await h.engine.sceneDidActivate()
            let later = try #require(await values.next())
            #expect(later.probedAt > forced.probedAt)
            // Keep-alive followed the foreground the activation asserted (§6.4): none plays with the scene active.
            #expect(await h.services.ringer.isKeepingAlive == false)
        }
    }
}
#endif
