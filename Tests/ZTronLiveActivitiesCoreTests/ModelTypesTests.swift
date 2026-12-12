import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

@Suite struct PCMTrackTests {
    @Test func constructorsClamp() {
        #expect(PCMTrack.mono().sampleRate == 44_100)
        #expect(PCMTrack.mono().channels == 1)
        #expect(PCMTrack.stereo().channels == 2)
        #expect(PCMTrack.mono(sampleRate: 1_000).sampleRate == 8_000)
        #expect(PCMTrack.mono(sampleRate: 96_000).sampleRate == 48_000)
        #expect(PCMTrack.mono(sampleRate: .nan).sampleRate == 44_100)
        #expect(PCMTrack(sampleRate: 44_100, channels: 5, samples: [1, 2, 3]).channels == 1)
        #expect(PCMTrack(sampleRate: 44_100, channels: 2, samples: [1, 2, 3]).samples == [1, 2])
    }

    @Test func appendingKeepsWholeFrames() {
        let stereo = PCMTrack.stereo(sampleRate: 8_000).appending([0.1, 0.2, 0.3])
        #expect(stereo.samples == [0.1, 0.2])
        #expect(stereo.duration == .seconds(1 / 8_000))
        #expect(PCMTrack.mono().duration == .zero)
    }

    @Test func sineAndSilence() {
        let track = PCMTrack.mono(sampleRate: 8_000).appendingSine(frequency: 440, duration: .seconds(0.5))
        #expect(track.samples.count == 4_000)
        #expect(track.samples[0] == 0)
        #expect(abs(track.samples[1_000]) <= 0.5)
        #expect(track.samples.contains { $0 > 0.4 })
        let stereo = PCMTrack.stereo(sampleRate: 8_000).appendingSine(frequency: 440, duration: .seconds(0.001), amplitude: 1)
        #expect(stereo.samples.count == 16)
        #expect(stereo.samples[2] == stereo.samples[3])
        #expect(track.appendingSine(frequency: .nan, duration: .seconds(1)) == track)
        #expect(track.appendingSine(frequency: 440, duration: .zero) == track)
        #expect(track.appendingSine(frequency: 440, duration: .seconds(1e300)) == track)
        #expect(track.appendingSilence(.seconds(0.25)).samples.count == 6_000)
        #expect(track.appendingSilence(.seconds(0.25)).samples.suffix(2_000).allSatisfy { $0 == 0 })
        #expect(track.appendingSilence(.zero) == track)
        #expect(track.appendingSilence(.seconds(1e300)) == track)
    }

    @Test func repeating() {
        let track = PCMTrack.mono(sampleRate: 8_000).appending([0.5, -0.5])
        #expect(track.repeated(3).samples == [0.5, -0.5, 0.5, -0.5, 0.5, -0.5])
        #expect(track.repeated(1) == track)
        #expect(track.repeated(0) == track)
        #expect(track.repeated(-4) == track)
        #expect(track.repeated(Int.max) == track)
        #expect(PCMTrack.mono().repeated(5) == PCMTrack.mono())
    }
}

@Suite struct DeliveryTypesTests {
    @Test func rungsAreOrderedByGuarantee() {
        #expect(DeliveryRung.inProcessOnly < .notification)
        #expect(DeliveryRung.notification < .criticalNotification)
        #expect(DeliveryRung.criticalNotification < .privateClock)
        #expect(DeliveryRung.privateClock < .alarmKit)
        let rungs: [DeliveryRung] = [.inProcessOnly, .notification, .criticalNotification, .privateClock, .alarmKit]
        #expect(rungs.map(\.rawValue) == [0, 1, 2, 3, 4])
        #expect(rungs.sorted() == rungs)
    }

    @Test func deliverySnapshotKeepsItsFields() {
        let delivery = Delivery(rung: .notification, survivesTermination: true, breaksThroughSilentMode: false,
                                breaksThroughFocus: true, customSoundInBackground: true, timeoutEnforced: true,
                                precision: .seconds(1), burstCount: 4, materializedOccurrences: 1)
        #expect(delivery.rung == .notification)
        #expect(delivery.survivesTermination)
        #expect(delivery.breaksThroughSilentMode == false)
        #expect(delivery.breaksThroughFocus)
        #expect(delivery.customSoundInBackground)
        #expect(delivery.timeoutEnforced)
        #expect(delivery.precision == .seconds(1))
        #expect(delivery.burstCount == 4)
        #expect(delivery.materializedOccurrences == 1)
    }

    @Test(arguments: [(Audibility.SilentMode.on, false), (.off, true), (.unknown, true)])
    func audibility(silent: Audibility.SilentMode, audible: Bool) {
        let probe = Audibility(silentMode: silent, focus: .inactive, probedAt: Date(timeIntervalSince1970: 1))
        #expect(probe.notificationsAreAudible == audible)
        #expect(probe.focus == .inactive)
        #expect(probe.probedAt == Date(timeIntervalSince1970: 1))
    }

    static func authorization(notifications: Authorization.Status = .unavailable, critical: Authorization.Status = .unavailable,
                              alarms: Authorization.Status = .unavailable) -> Authorization {
        Authorization(notifications: notifications, timeSensitive: .unavailable, criticalAlerts: critical, alarms: alarms,
                      liveActivities: .unavailable, focusStatus: .unavailable)
    }

    @Test(arguments: [
        (authorization(alarms: .authorized), DeliveryRung.alarmKit),
        (authorization(notifications: .denied, alarms: .authorized), .alarmKit),
        (authorization(notifications: .authorized, critical: .authorized), .criticalNotification),
        (authorization(notifications: .authorized, critical: .authorized, alarms: .denied), .criticalNotification),
        (authorization(notifications: .provisional, critical: .authorized), .notification),
        (authorization(notifications: .authorized, critical: .denied), .notification),
        (authorization(notifications: .authorized), .notification),
        (authorization(notifications: .provisional), .notification),
        (authorization(notifications: .denied), .inProcessOnly),
        (authorization(notifications: .notDetermined, alarms: .notDetermined), .inProcessOnly),
        (authorization(notifications: .restricted), .inProcessOnly),
        (.unavailable, .inProcessOnly),
    ])
    func bestRungFollowsD1(authorization: Authorization, rung: DeliveryRung) {
        #expect(authorization.bestRung == rung)
    }

    @Test func authorizationFieldsAndUnavailable() {
        let all = Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .denied,
                                alarms: .notDetermined, liveActivities: .provisional, focusStatus: .restricted)
        #expect(all.timeSensitive == .authorized)
        #expect(all.liveActivities == .provisional)
        #expect(all.focusStatus == .restricted)
        #expect(Authorization.unavailable.notifications == .unavailable)
        #expect(Authorization.unavailable.alarms == .unavailable)
    }
}

@Suite struct SnapshotTypesTests {
    @Test func hostManifest() {
        let manifest = HostManifest(supportsLiveActivities: true, hasAlarmKitUsageDescription: true, hasFocusUsageDescription: false,
                                    hasAudioBackgroundMode: true, urlScheme: "ztron", appGroup: "group.ztron")
        #expect(manifest.supportsLiveActivities && manifest.hasAlarmKitUsageDescription && manifest.hasAudioBackgroundMode)
        #expect(manifest.hasFocusUsageDescription == false)
        #expect(manifest.urlScheme == "ztron")
        #expect(manifest.appGroup == "group.ztron")
        #expect(HostManifest.empty.urlScheme == nil)
        #expect(HostManifest.empty.supportsLiveActivities == false)
    }

    @Test func soundAssetAndOccurrence() throws {
        #expect(SoundAsset.system.digest == "system")
        #expect(SoundAsset.system.notificationFileName == nil)
        #expect(SoundAsset.system.playbackURL == nil)
        let asset = SoundAsset(digest: "0123456789abcdef", notificationFileName: "ztron-0123456789abcdef.caf",
                               playbackURL: URL(fileURLWithPath: "/tmp/x.caf"), duration: .seconds(45),
                               notificationDuration: .seconds(29.5), bundledFileName: "x.caf")
        #expect(asset.bundledFileName == "x.caf")
        #expect(asset.duration == .seconds(45))
        #expect(try JSONDecoder().decode(SoundAsset.self, from: JSONEncoder().encode(asset)) == asset)
        let occurrence = Occurrence(date: Date(timeIntervalSince1970: 5), index: 2, requestIdentifiers: ["ztron.a.2.0"], fired: false)
        #expect(occurrence.index == 2)
        #expect(occurrence.requestIdentifiers == ["ztron.a.2.0"])
        #expect(occurrence.fired == false)
    }

    @Test func ticketAndRequestSpec() {
        let alarm = Alarm.countdown("c", .minutes(1))
        let delivery = Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false,
                                breaksThroughFocus: false, customSoundInBackground: false, timeoutEnforced: true,
                                precision: .seconds(1), burstCount: 0, materializedOccurrences: 0)
        let date = Date(timeIntervalSince1970: 10)
        let ticket = AlarmTicket(id: alarm.id, alarm: alarm, delivery: delivery, scheduledAt: date, nextFireDate: date.addingTimeInterval(60),
                                 occurrences: [date.addingTimeInterval(60)], liveActivityID: "activity")
        #expect(ticket.id == "c")
        #expect(ticket.alarm == alarm)
        #expect(ticket.delivery == delivery)
        #expect(ticket.nextFireDate == date.addingTimeInterval(60))
        #expect(ticket.occurrences.count == 1)
        #expect(ticket.liveActivityID == "activity")
        let spec = NotificationRequestSpec(identifier: "ztron.c.1.0", trigger: .at(date), title: "T", body: "B", threadIdentifier: "ztron.c",
                                           soundFileName: nil, critical: false, userInfo: ["ztron.id": "c"])
        #expect(spec.identifier == "ztron.c.1.0")
        #expect(spec.trigger == .at(date))
        #expect(spec.title == "T" && spec.body == "B" && spec.threadIdentifier == "ztron.c")
        #expect(spec.soundFileName == nil && spec.critical == false)
        #expect(spec.userInfo == ["ztron.id": "c"])
        #expect(NotificationRequestSpec.Trigger.weekly(weekday: .monday, hour: 7, minute: 0) != .repeating(every: .minutes(1)))
    }
}

@Suite struct ScheduledAlarmTests {
    static let delivery = Delivery(rung: .notification, survivesTermination: true, breaksThroughSilentMode: false,
                                   breaksThroughFocus: true, customSoundInBackground: true, timeoutEnforced: true,
                                   precision: .seconds(1), burstCount: 1, materializedOccurrences: 1)
    static let asset = SoundAsset(digest: "0123456789abcdef", notificationFileName: "ztron-0123456789abcdef.caf", playbackURL: nil,
                                  duration: .seconds(3), notificationDuration: .seconds(3), bundledFileName: nil)

    static func record(_ alarm: Alarm) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: Date(timeIntervalSince1970: 100), delivery: delivery,
                       occurrences: [Occurrence(date: Date(timeIntervalSince1970: 160), index: 1, requestIdentifiers: ["ztron.a.1.0"], fired: false)],
                       liveActivityID: nil, alarmKitID: AlarmID("a").alarmKitUUID, keepAlive: true, criticalAlerts: false)
    }

    @Test(arguments: [AlarmSound.system, .bundled("ding.mp3"), .file(URL(fileURLWithPath: "/tmp/d.wav")), .prepared(asset)])
    func alarmRoundTripsEveryFieldButPCM(sound: AlarmSound) {
        let alarm = Alarm.at("a", hour: 6, minute: 45).weekly(.monday, .wednesday).titled("Wake").subtitled("up")
            .sound(sound).ringsUntilStopped(timeout: .minutes(3)).liveActivity().artwork("sun")
        let record = Self.record(alarm)
        #expect(record.alarm == alarm)
        #expect(record.id == "a" && record.keepAlive && record.criticalAlerts == false)
        #expect(record.alarmKitID == AlarmID("a").alarmKitUUID)
        #expect(record.occurrences.count == 1 && record.liveActivityID == nil)
    }

    @Test func pcmSoundsRestoreAsPreparedAssets() {
        let alarm = Alarm.every("p", .minutes(2)).sound(.pcm(.mono().appendingSilence(.seconds(0.1)))).ringsOnce().noLiveActivity()
        let record = Self.record(alarm)
        #expect(record.soundOrigin == .prepared)
        #expect(record.alarm == alarm.sound(.prepared(Self.asset)))
        #expect(record.alarm.ringing == .once)
        #expect(record.alarm.wantsLiveActivity == false)
    }

    @Test func codableRoundTrip() throws {
        let alarm = Alarm.countdown("c", .minutes(5)).sound(.bundled("d.caf")).ringsUntilStopped().liveActivity().artwork("x")
        let record = Self.record(alarm)
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(ScheduledAlarm.self, from: data)
        #expect(decoded == record)
        #expect(decoded.alarm == alarm)
        #expect(decoded.delivery == Self.delivery)
    }
}
