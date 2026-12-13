#if os(iOS)
import ActivityKit
import Foundation
import SwiftUI
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// T-AVL-1 (R-01, R-22): every gate of SPEC §8.7 and §9.3, both branches, one test per row; the name of each test is
/// the row. Where a branch lives in another bundle the test names the covering test:
///
/// | Gate (§8.7 / §9.3) | Fallback branch | Tests |
/// |---|---|---|
/// | Live Activities ≥ 16.2 | presenter `.unavailable`, request throws, calls no-op | `gate_liveActivities_16_2_*` here; `SystemActivityTests` (available, hosted) |
/// | `Button(intent:)` Stop ≥ 17 | `Link`/`widgetURL` with a scheme, nothing otherwise | `gate_stopButton_17_*` here (the link's input); `StopControlGateTests` (Widget bundle, both renders) |
/// | AlarmKit rung ≥ 26 | ladder continues at C/D/E | `gate_alarmKit_26_*` here; `SystemAlarmKitTests` (26.4 leg), `LadderTests` (Core) |
/// | Private clock ≤ 16.4 ∧ flag ∧ probe | ladder continues at C/D/E | `gate_privateClock_*` here (both builds); the rung itself is T-PRV (`PrivateClockRungTests`, P8) |
/// | `Text(timerInterval:)` in `AlarmCountdown` ≥ 16 | `Text(_:style: .timer)` | `gate_alarmCountdown_16_*` here; `AlarmCountdownTests` |
/// | `.timeSensitive`, `INFocusStatusCenter`, `.task(id:)`, `scenePhase` ≥ 15 | none needed | `gate_floor_15_*` here |
@Suite struct AvailabilityGateTests {
    static let manifest = HostManifest(supportsLiveActivities: true, hasAlarmKitUsageDescription: false,
                                       hasFocusUsageDescription: false, hasAudioBackgroundMode: false,
                                       urlScheme: "demo", appGroup: nil)
    static let delivery = Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false,
                                   breaksThroughFocus: false, customSoundInBackground: false, timeoutEnforced: true,
                                   precision: .seconds(1), burstCount: 0, materializedOccurrences: 0)

    @Test func gate_liveActivities_16_2_fallback_presenterIsUnavailableAndEveryCallIsANoOp() async throws {
        let fallback = ActivityKitPresenter(manifest: Self.manifest, available: false)
        #expect(await fallback.enabled() == .unavailable)
        let now = Date()
        let scheduled = ScheduledAlarm(alarm: .countdown("avl", .minutes(1)), asset: .system, scheduledAt: now, delivery: Self.delivery,
                                       occurrences: [], liveActivityID: nil, alarmKitID: nil, keepAlive: false, criticalAlerts: false)
        let error = await #expect(throws: AlarmError.self) {
            try await fallback.request(scheduled, phase: .counting(start: now, fire: now.addingTimeInterval(60)), staleDate: nil)
        }
        guard case .backend? = error else {
            Issue.record("expected .backend, got \(String(describing: error))")
            return
        }
        await fallback.update("x", phase: .ringing(since: now), staleDate: nil)
        await fallback.end("x", phase: .finished(at: now), dismissAfter: now)
        #expect(await fallback.activeIDs() == [])
        // Without NSSupportsLiveActivities the available presenter reports `.unavailable` as well (§7.3).
        #expect(await ActivityKitPresenter(manifest: .empty, available: true).enabled() == .unavailable)
    }

    @Test func gate_liveActivities_16_2_available_presenterReadsActivityKit() async {
        let presenter = ActivityKitPresenter(manifest: Self.manifest)
        if #available(iOS 16.2, *) {
            #expect(ActivityKitPresenter.platformHasActivities && presenter.available)
            if TestHostEnvironment.isHosted {
                let expected: Authorization.Status = ActivityAuthorizationInfo().areActivitiesEnabled ? .authorized : .denied
                #expect(await presenter.enabled() == expected)
            }
        } else {
            #expect(ActivityKitPresenter.platformHasActivities == false && presenter.available == false)
            #expect(await presenter.enabled() == .unavailable)
        }
    }

    @Test func gate_stopButton_17_fallback_linkNeedsAScheme_renderedBy_StopControlGateTests() throws {
        // The 16.x link exists only with a scheme (§8.5); the Widget bundle renders both controls (`StopControlGateTests`).
        #expect(StopLink.url(scheme: "demo", id: "avl") == URL(string: "demo://ztron-alarm/stop/avl"))
        #expect(StopLink.url(scheme: nil, id: "avl") == nil && StopLink.url(scheme: "", id: "avl") == nil)
        if #available(iOS 16.2, *) {
            let attributes = TimerActivityAttributes(alarmID: "avl", title: "T", subtitle: "", artworkName: nil, ringing: .once,
                                                     schemeStopURL: StopLink.url(scheme: Self.manifest.urlScheme, id: "avl"))
            #expect(attributes.schemeStopURL != nil)
            let snapshot = ActivitySnapshot(attributes: attributes, state: .init(phase: .counting(start: Date(), fire: Date().addingTimeInterval(60))), isStale: false)
            #expect(snapshot.stopURL == attributes.schemeStopURL)
        }
    }

    @Test func gate_alarmKit_26_rungIsNilBelow26AndAlarmKitOn26() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-avl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = SystemClockBackend(storageURL: root)
        if #available(iOS 26.0, *) {
            #expect(await backend.rung == .alarmKit)
            #expect(TestHostEnvironment.isIOS26)
        } else {
            #expect(await backend.rung == nil)
            #expect(await backend.authorization() == .unavailable)
            #expect(await backend.requestAuthorization() == .unavailable)
            #expect(await backend.scheduledIDs() == nil)
            #expect(TestHostEnvironment.isIOS26 == false)
            // The ladder continues at C/D/E: no clock rung is eligible for an alarm-grade one-shot.
            let rungs = Ladder.eligibleRungs(for: .countdown("avl", .minutes(1)).ringsUntilStopped(), authorization: .unavailable,
                                             clockRung: nil, criticalAlerts: false)
            #expect(rungs == [.inProcessOnly])
        }
    }

    /// Both builds: the default one has no rung; the flagged one (P8, Appendix C-27) is version-gated on every
    /// installed runtime, so the dispatch answers the same. The rung's own gate is T-PRV (`PrivateClockRungTests`).
    @Test func gate_privateClock_16_4_noRungOnTheseRuntimes_theRungItselfIsTPRV() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-avl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if #available(iOS 26.0, *) {
            #expect(await SystemClockBackend(storageURL: root).rung == .alarmKit)
        } else {
            #expect(await SystemClockBackend(storageURL: root).rung == nil)
        }
        #if ZTRON_PRIVATE_ALARMS
        // Flagged build: the real runtime is above the 16.4 cutoff here, so the loader is never called (§7.6).
        let state = PrivateClockState(runtime: SystemPrivateClockRuntime(), storageURL: root)
        #expect(await state.evaluate() != .eligible)
        #expect(await state.report.contains("the loader was not called"))
        #endif
        // With the rung eligible the ladder takes B for alarm-grade one-shots (T-LAD covers the matrix).
        let rungs = Ladder.eligibleRungs(for: .countdown("avl", .minutes(1)).ringsUntilStopped(), authorization: .unavailable,
                                         clockRung: .privateClock, criticalAlerts: false)
        #expect(rungs == [.privateClock, .inProcessOnly])
    }

    @MainActor
    @Test func gate_alarmCountdown_16_timerInterval_fallback_15_timerStyle_bothRender() throws {
        guard #available(iOS 16.0, *) else { return }
        let phase = AlarmCountdown.Phase.counting(start: Date(), fire: Date().addingTimeInterval(45))
        for (view, name) in [(AlarmCountdown("avl", fixed: phase), "16+"), (AlarmCountdown("avl", fixed: phase).usingTimerInterval(false), "15")] {
            let renderer = ImageRenderer(content: view.frame(width: 200))
            renderer.scale = 2
            let image = try #require(renderer.cgImage, "\(name) rendered nothing")
            #expect(image.width == 400 && image.height > 0, "\(name)")
        }
    }

    @Test func gate_floor_15_timeSensitiveFocusCenterAndSwiftUIStateNeedNoFallback() {
        let spec = NotificationRequestSpec(identifier: "ztron.avl.1.0", trigger: .at(Date().addingTimeInterval(60)), title: "D", body: "",
                                           threadIdentifier: "ztron.avl", soundFileName: nil, critical: false, userInfo: [:])
        #expect(NotificationRung.request(for: spec).content.interruptionLevel == .timeSensitive)
        #expect(FocusProbe.status(.authorized) == .authorized && FocusProbe.focus(.authorized, isFocused: true) == .active)
        #expect(SilentModeProbe.classify(elapsed: .seconds(0.2)) == .unknown)
    }
}
#endif
