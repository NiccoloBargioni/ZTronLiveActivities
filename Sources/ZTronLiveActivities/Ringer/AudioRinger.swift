#if os(iOS)
import AVFAudio
import Foundation
import ZTronLiveActivitiesCore

/// Rung E (SPEC §5.4, §6.4, §7.4): one `AVAudioPlayer` over the asset's playback file or the bundled chime, looping for
/// alarm-grade rings; a second, silent player for the keep-alive loop; the session lease around both; the interruption
/// observer. Every piece of state lives inside the actor (the dedicated serial executor of §7.4). `stop()` calls
/// `player.stop()` before anything else (T-PRF-2). The soonest alarm's player is prepared inside `ring` (no
/// `prepare` requirement exists on `AlarmRinger`; `prepareToPlay()` runs before `play()`).
package actor AudioRinger: AlarmRinger {
    /// The bundled default chime (2 s), played for `SoundAsset.system`.
    package static let defaultResource = "ztron-default"

    /// `manifest.hasAudioBackgroundMode`: without it `keepAlive` is a silent no-op (§6.4).
    private let keepAliveAllowed: Bool
    private var player: AVAudioPlayer?
    private var ducking = false
    private var silence: AVAudioPlayer?
    private var interruptions: Task<Void, Never>?

    package init(keepAliveAllowed: Bool = false) {
        self.keepAliveAllowed = keepAliveAllowed
    }

    deinit {
        interruptions?.cancel()
    }

    /// Starts playback and returns once it has started. A ring in progress is replaced (one voice, §6.1).
    package func ring(_ asset: SoundAsset, loop: Bool, ducking: Bool) async throws {
        let next = try Self.makePlayer(for: asset)
        next.numberOfLoops = loop ? -1 : 0
        _ = next.prepareToPlay()
        player?.stop()
        player = nil
        try AudioSessionLease.activate(ducking: ducking)
        self.ducking = ducking
        guard next.play() else {
            settleSession()
            throw AlarmError.backend("playback did not start")
        }
        player = next
        observeInterruptions()
    }

    /// `player.stop()` first (≤ 20 ms to silence), then the session is released unless the keep-alive loop still plays.
    package func stop() async {
        if let ringing = player {
            ringing.stop()
            lastSilence = (DispatchTime.now().uptimeNanoseconds, ringing.isPlaying)
        }
        player = nil
        settleSession()
    }

    /// When `stop()` last silenced a ring (`DispatchTime` uptime, nanoseconds) and whether that player still reported
    /// playing right after its `stop()`: what T-PRF-2 times (SPEC §11: `stop()` → `isPlaying == false`).
    package private(set) var lastSilence: (uptime: UInt64, stillPlaying: Bool)?

    package var isRinging: Bool { player?.isPlaying ?? false }

    /// The silent loop (§6.4): starts over a `.mixWithOthers` session when nothing rings, stops and releases the
    /// session when nothing else plays. A no-op when the host lacks the audio background mode.
    package func keepAlive(_ on: Bool) async {
        guard keepAliveAllowed else { return }
        if on {
            guard silence == nil, let loop = try? KeepAlive.makePlayer() else { return }
            if player == nil {
                guard (try? AudioSessionLease.activate(ducking: false)) != nil else { return }
                ducking = false
            }
            guard loop.play() else { return }
            silence = loop
            observeInterruptions()
        } else {
            silence?.stop()
            silence = nil
            settleSession()
        }
    }

    /// Whether the keep-alive loop plays right now.
    package var isKeepingAlive: Bool { silence?.isPlaying ?? false }

    /// Whether a session of ours is held: a ring or the keep-alive loop exists, playing or paused by an interruption
    /// (the Silent Mode probe's precondition, §7.5).
    package var holdsAudioSession: Bool { player != nil || silence != nil }

    // MARK: Session and interruptions

    /// After a voice ended: nothing left → the session is released; only the silent loop left after an alarm-grade
    /// ring → back to `.mixWithOthers`.
    private func settleSession() {
        if player == nil, silence == nil {
            AudioSessionLease.deactivate()
        } else if player == nil, ducking {
            ducking = false
            try? AudioSessionLease.activate(ducking: false)
        }
    }

    /// `.began` pauses, `.ended` with `.shouldResume` resumes (§6.4); observed for the ringer's lifetime once anything played.
    private func observeInterruptions() {
        guard interruptions == nil else { return }
        interruptions = Task.detached { [weak self] in
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                guard let interruption = AudioSessionLease.interruption(of: note) else { continue }
                await self?.handle(interruption)
            }
        }
    }

    private func handle(_ interruption: AudioSessionLease.Interruption) {
        switch interruption {
        case .began:
            player?.pause()
            silence?.pause()
        case .ended(let shouldResume):
            guard shouldResume else { return }
            if player != nil || silence != nil { try? AudioSessionLease.activate(ducking: ducking) }
            _ = player?.play()
            _ = silence?.play()
        }
    }

    /// A player over `asset.playbackURL`, or over the bundled chime for `.system`; `soundUnreadable` when neither opens.
    private static func makePlayer(for asset: SoundAsset) throws -> AVAudioPlayer {
        guard let url = asset.playbackURL ?? Bundle.module.url(forResource: defaultResource, withExtension: "caf") else {
            throw AlarmError.soundUnreadable("\(defaultResource).caf is missing from the package bundle")
        }
        do {
            return try AVAudioPlayer(contentsOf: url)
        } catch {
            throw AlarmError.soundUnreadable("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
#endif
