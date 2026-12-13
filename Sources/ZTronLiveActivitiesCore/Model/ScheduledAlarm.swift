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
    public let date: Date
    /// 1-based.
    public let index: Int
    /// The notification request identifiers that hold slots for this occurrence (≤ `Delivery.burstCount`, I-4).
    public let requestIdentifiers: [String]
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

    public let id: AlarmID
    public let schedule: Schedule
    public let title: String
    public let subtitle: String
    public let ringing: Ringing
    public let wantsLiveActivity: Bool
    public let artworkName: String?
    package let soundOrigin: SoundOrigin
    public let asset: SoundAsset
    public let scheduledAt: Date
    public let delivery: Delivery
    /// Strictly increasing in date (I-4).
    public let occurrences: [Occurrence]
    public let liveActivityID: String?
    public let alarmKitID: UUID?
    public let keepAlive: Bool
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
