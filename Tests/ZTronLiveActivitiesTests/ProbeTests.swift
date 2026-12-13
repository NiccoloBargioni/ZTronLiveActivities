#if os(iOS)
import Foundation
import Intents
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-PRB-1 (R-12) and T-PRB-2 (R-13) as far as a simulator can take them (SPEC §7.5, Appendix E-1, C-23): the
/// classification rule at the frozen thresholds, the simulator precondition (`.unknown` without playing), the ringer
/// preconditions, and the Focus mappings as pure functions. The device thresholds are the author's E-1 run
/// (`Documentation/probes.md`, `--silent-probe`).
@Suite struct ProbeTests {
    @Test(arguments: [(50.0, Audibility.SilentMode.on), (100, .on), (200, .unknown), (350, .off), (600, .off)])
    func classifiesCompletionTimes(milliseconds: Double, expected: Audibility.SilentMode) {
        #expect(SilentModeProbe.classify(elapsed: .seconds(milliseconds / 1_000)) == expected)
    }

    @Test func thresholdsAreTheFrozenDefaults() {
        #expect(SilentModeProbe.onThreshold == .seconds(0.1) && SilentModeProbe.offThreshold == .seconds(0.35))
        #expect(SilentModeProbe.classify(elapsed: .zero) == .on && SilentModeProbe.classify(elapsed: .seconds(10)) == .off)
        #expect(SilentModeProbe.resource == KeepAlive.resource)
    }

    @Test func simulatorProbeIsUnknownWithoutPlaying() async {
        let probe = SilentModeProbe()
        #expect(SilentModeProbe.isSimulator)
        #expect(await probe.blocker() == .simulator)
        let start = DispatchTime.now().uptimeNanoseconds
        #expect(await probe.probe() == .unknown)
        // The 0.5 s sound was not played: the answer came well inside its duration.
        #expect(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 < 250)
    }

    /// The measuring half of the probe, which `probe()` skips on the simulator (it is what the E-1 harness and T-PRF-8
    /// run on a device): the 0.5 s silent sound plays through `AudioServicesPlaySystemSoundWithCompletion` and its
    /// completion arrives (C-23). The simulator has no ringer switch, so only the completion and a sane span are
    /// asserted, never a classification. The measurement runs in its own task: a completion that never came would
    /// fail this test after 30 s instead of suspending the run.
    @Test(.enabled(if: TestHostEnvironment.isHosted, "plays a system sound inside the test host"))
    func measuringCompletesOnTheSimulator() async throws {
        let result = Locked<Span??>(nil)
        Task {
            let span = await SilentModeProbe.measure()
            result.modify { $0 = .some(span) }
        }
        #expect(await settle(seconds: 30) { result.read { $0 != nil } }, "the completion arrives")
        let elapsed = try #require(result.read { $0 } ?? nil)
        #expect(elapsed.seconds >= 0 && elapsed.seconds < 30)
    }

    @Test(.enabled(if: TestHostEnvironment.isHosted, "the ringer needs the test host's audio session"))
    func ringerPreconditionsComeFirst() async throws {
        let ringer = AudioRinger(keepAliveAllowed: true)
        let probe = SilentModeProbe(ringer: ringer)
        #expect(await probe.blocker() == .simulator)
        try await ringer.ring(.system, loop: true, ducking: true)
        #expect(await probe.blocker() == .ringerBusy)
        #expect(await probe.probe() == .unknown)
        await ringer.stop()
        #expect(await probe.blocker() == .simulator)
        await ringer.keepAlive(true)
        #expect(await ringer.isKeepingAlive)
        #expect(await ringer.holdsAudioSession)
        #expect(await probe.blocker() == .ringerBusy)
        await ringer.keepAlive(false)
        #expect(await ringer.holdsAudioSession == false)
        #expect(await probe.blocker() == .simulator)
        let composed = SystemAudibilityProbe(ringer: ringer)
        let audibility = await composed.probe()
        #expect(audibility.silentMode == .unknown && audibility.focus == .notAuthorized)
    }

    @Test(arguments: [INFocusStatusAuthorizationStatus.notDetermined, .restricted, .denied, .authorized], [true, false, nil] as [Bool?])
    func focusMapping(status: INFocusStatusAuthorizationStatus, isFocused: Bool?) {
        let focus = FocusProbe.focus(status, isFocused: isFocused)
        switch (status, isFocused) {
        case (.authorized, true?): #expect(focus == .active)
        case (.authorized, false?): #expect(focus == .inactive)
        case (.authorized, nil): #expect(focus == .unknown)
        default: #expect(focus == .notAuthorized)
        }
    }

    @Test func focusAuthorizationMapping() {
        #expect(FocusProbe.status(.notDetermined) == .notDetermined)
        #expect(FocusProbe.status(.restricted) == .unavailable)
        #expect(FocusProbe.status(.denied) == .denied)
        #expect(FocusProbe.status(.authorized) == .authorized)
    }

    @Test(.enabled(if: TestHostEnvironment.isHosted, "reads INFocusStatusCenter inside the test host"))
    func focusProbeWithoutTheUsageDescriptionIsNotAuthorized() async {
        // The host declares no NSFocusStatusUsageDescription (Appendix C-12), so nothing ever asked.
        #expect(HostManifest(bundle: .main).hasFocusUsageDescription == false)
        let probe = FocusProbe()
        #expect(await probe.probe() == .notAuthorized)
        let status = await probe.authorization()
        print("T-PRB-2: INFocusStatusCenter.authorizationStatus on the test host maps to \(status)")
        #expect(status != .authorized)
    }
}
#endif
