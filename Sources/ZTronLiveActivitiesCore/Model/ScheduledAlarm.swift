import Foundation

/// A prepared sound (SPEC §4.4): the files the rungs play, keyed by a content digest.
public struct SoundAsset: Hashable, Sendable, Codable {
    /// 16 hex characters of SHA-256 over the source bytes or the PCM samples; `"system"` for `.system`.
    public let digest: String
    /// `ztron-<digest>.caf` in the app container's `Library/Sounds`; `nil` for `.system`.
    public let notificationFileName: String?
    /// The full-length file for in-process playback; `nil` for `.system` (the package chime is used).
    public let playbackURL: URL?
    /// Full length.
    public let duration: Span
    /// The length of the notification variant, which also spaces a burst's requests (D-8).
    /// At most 29.5 s.
    public let notificationDuration: Span
    /// For `.bundled` sounds already in caf/wav/aiff form (rung A2).
    public let bundledFileName: String?

    package init(digest: String, notificationFileName: String?, playbackURL: URL?, duration: Span,
                notificationDuration: Span, bundledFileName: String?) {
        self.digest = digest
        self.notificationFileName = notificationFileName
        self.playbackURL = playbackURL
        self.duration = duration
        self.notificationDuration = notificationDuration
        self.bundledFileName = bundledFileName
    }

    /// The asset of `AlarmSound.system`.
    package static let system = SoundAsset(digest: "system", notificationFileName: nil, playbackURL: nil,
                                          duration: .seconds(2), notificationDuration: .seconds(2), bundledFileName: nil)
}

/// One future or past firing of a scheduled alarm (SPEC §4.6).
public struct Occurrence: Hashable, Sendable, Codable {
    /// The occurrence's fire date (§4.3).
    public let date: Date
    /// The number `.fired(occurrence:)` reports: `k` if periodic, the weekday if weekly, else 1 (Appendix C-11).
    /// 1-based.
    public let index: Int
    /// The notification request identifiers that hold slots for this occurrence (≤ `Delivery.burstCount`, I-4).
    public let requestIdentifiers: [String]
    /// True once the engine emitted `.fired` for this occurrence; finding the same fire again emits nothing (I-6).
    public let fired: Bool

    package init(date: Date, index: Int, requestIdentifiers: [String], fired: Bool) {
        self.date = date
        self.index = index
        self.requestIdentifiers = requestIdentifiers
        self.fired = fired
    }
}

/// The registry's record of a scheduled alarm (SPEC §4.6) and the snapshot the rungs receive (§5).
public struct ScheduledAlarm: Hashable, Sendable, Codable {
    /// Where the sound came from, so a restored ticket can report `alarm.sound`.
    package enum SoundOrigin: Hashable, Sendable, Codable {
        case system
        case bundled(String)
        case file(URL)
        /// A `.pcm` source: only the prepared asset survives.
        case prepared
    }

    /// The alarm's id, the registry key (§4.6).
    public let id: AlarmID
    /// `Alarm.schedule` as declared.
    public let schedule: Schedule
    /// `Alarm.title`, at most 120 characters (I-2).
    public let title: String
    /// `Alarm.subtitle`, at most 120 characters (I-2).
    public let subtitle: String
    /// `Alarm.ringing`.
    public let ringing: Ringing
    /// `Alarm.wantsLiveActivity` (D-9).
    public let wantsLiveActivity: Bool
    /// `Alarm.artworkName`, at most 64 characters (I-2).
    public let artworkName: String?
    package let soundOrigin: SoundOrigin
    /// The prepared sound the rungs play in place of `Alarm.sound` (§4.4).
    public let asset: SoundAsset
    /// When the alarm was scheduled: the origin of a `.countdown` and of a `.periodic` without `from` (§4.3).
    public let scheduledAt: Date
    /// The rung the alarm is on and what it guarantees (D-3), re-planned by the budget (D-7) and on degradation (D-5).
    public let delivery: Delivery
    /// Strictly increasing in date (I-4).
    public let occurrences: [Occurrence]
    /// The id of the activity the engine holds for the alarm; `nil` when it holds none, as on rung A (D-9).
    public let liveActivityID: String?
    /// `id.alarmKitUUID` while the alarm is on rung A; `nil` on every other rung (§4.1).
    public let alarmKitID: UUID?
    /// Whether the alarm was scheduled through `AlarmCenter.keepingAliveInBackground()`, the keep-alive mode (§6.4).
    public let keepAlive: Bool
    /// Whether the alarm was scheduled through `AlarmCenter.withCriticalAlerts()`, the mode rung C requires (D-1).
    public let criticalAlerts: Bool

    package init(alarm: Alarm, asset: SoundAsset, scheduledAt: Date, delivery: Delivery, occurrences: [Occurrence],
                liveActivityID: String?, alarmKitID: UUID?, keepAlive: Bool, criticalAlerts: Bool) {
        id = alarm.id
        schedule = alarm.schedule
        title = alarm.title
        subtitle = alarm.subtitle
        ringing = alarm.ringing
        wantsLiveActivity = alarm.wantsLiveActivity
        artworkName = alarm.artworkName
        switch alarm.sound {
        case .system: soundOrigin = .system
        case .bundled(let name): soundOrigin = .bundled(name)
        case .file(let url): soundOrigin = .file(url)
        case .pcm, .prepared: soundOrigin = .prepared
        }
        self.asset = asset
        self.scheduledAt = scheduledAt
        self.delivery = delivery
        self.occurrences = occurrences
        self.liveActivityID = liveActivityID
        self.alarmKitID = alarmKitID
        self.keepAlive = keepAlive
        self.criticalAlerts = criticalAlerts
    }

    /// The alarm as the host declared it, with `.prepared(asset)` standing in for a `.pcm` source.
    package var alarm: Alarm {
        let sound: AlarmSound
        switch soundOrigin {
        case .system: sound = .system
        case .bundled(let name): sound = .bundled(name)
        case .file(let url): sound = .file(url)
        case .prepared: sound = .prepared(asset)
        }
        var value = Alarm(id: id, schedule: schedule).titled(title).subtitled(subtitle).sound(sound).artwork(artworkName)
        value = wantsLiveActivity ? value.liveActivity() : value.noLiveActivity()
        if case .untilStopped(let timeout) = ringing { value = value.ringsUntilStopped(timeout: timeout) }
        return value
    }
}
