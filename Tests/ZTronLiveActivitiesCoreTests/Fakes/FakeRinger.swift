import Foundation
@testable import ZTronLiveActivitiesCore

/// Rung E as a recording fake (SPEC §5.4): every ring, stop and keep-alive call, and a switch that makes `ring` throw.
final class FakeRinger: AlarmRinger, @unchecked Sendable {
    struct Ring: Hashable { let asset: SoundAsset; let loop: Bool; let ducking: Bool }

    struct State {
        var rings: [Ring] = []
        var stops = 0
        var keepAlive: [Bool] = []
        var ringing = false
        var ringFailure: Error?
    }

    let state = Locked(State())
    let log: CallLog
    /// Closed by a test to park `ring` / `stop` mid-call.
    let ringGate = Gate()
    let stopGate = Gate()

    init(log: CallLog) { self.log = log }

    func ring(_ asset: SoundAsset, loop: Bool, ducking: Bool) async throws {
        log.record("ringer.ring(loop: \(loop))")
        await ringGate.pass()
        try state.modify { state in
            if let failure = state.ringFailure { throw failure }
            state.rings.append(Ring(asset: asset, loop: loop, ducking: ducking))
            state.ringing = true
        }
    }

    func stop() async {
        log.record("ringer.stop")
        await stopGate.pass()
        state.modify { $0.stops += 1; $0.ringing = false }
    }

    var isRinging: Bool {
        get async { state.read(\.ringing) }
    }

    func keepAlive(_ on: Bool) async {
        log.record("ringer.keepAlive(\(on))")
        state.modify { $0.keepAlive.append(on) }
    }

    // MARK: Test controls

    var rings: [Ring] { state.read(\.rings) }
    var stops: Int { state.read(\.stops) }
    var keepAliveCalls: [Bool] { state.read(\.keepAlive) }

    func failRings(with error: Error?) { state.modify { $0.ringFailure = error } }
}
