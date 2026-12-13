#if os(iOS)
import AlarmKit
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// The pure side of rung A (SPEC §7.2): the §7.2 mapping, the §4.4 sound rule, the error translation and the
/// `alarmUpdates` diff. Nothing here touches `AlarmManager`, so it runs unhosted; the types need the 26.4 leg.
@Suite(.enabled(if: TestHostEnvironment.isIOS26, "AlarmKit types exist from iOS 26 (the 26.4 leg)"))
struct AlarmKitMappingTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func scheduled(_ alarm: ZTronLiveActivitiesCore.Alarm, asset: SoundAsset = .system) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: now,
                       delivery: Ladder.delivery(rung: .alarmKit, authorization: Authorization.unavailableEverywhere, asset: asset, burstCount: 0, materialized: 1),
                       occurrences: [], liveActivityID: nil, alarmKitID: alarm.id.alarmKitUUID, keepAlive: false, criticalAlerts: false)
    }

    static let pcmAsset = SoundAsset(digest: "0123456789abcdef", notificationFileName: "ztron-0123456789abcdef.caf",
                                     playbackURL: URL(fileURLWithPath: "/tmp/0123456789abcdef.caf"), duration: .seconds(3),
                                     notificationDuration: .seconds(3), bundledFileName: nil)
    static let bundledAsset = SoundAsset(digest: "fedcba9876543210", notificationFileName: "ztron-fedcba9876543210.caf",
                                         playbackURL: URL(fileURLWithPath: "/tmp/chime.caf"), duration: .seconds(2),
                                         notificationDuration: .seconds(2), bundledFileName: "chime.caf")

    @available(iOS 26.0, *)
    @Test func schedulesMapPerSection7_2() throws {
        #expect(AlarmKitRung.countdownDuration(for: .countdown(.minutes(5))) == .init(preAlert: 300, postAlert: nil))
        #expect(AlarmKitRung.countdownDuration(for: .fixed(Self.now)) == nil)
        #expect(try AlarmKitRung.schedule(for: .countdown(.minutes(5))) == nil)
        #expect(try AlarmKitRung.schedule(for: .fixed(Self.now)) == .fixed(Self.now))
        #expect(try AlarmKitRung.schedule(for: .clock(hour: 7, minute: 30, repeatsOn: []))
            == .relative(.init(time: .init(hour: 7, minute: 30), repeats: .never)))
        #expect(try AlarmKitRung.schedule(for: .clock(hour: 7, minute: 30, repeatsOn: [.thursday, .monday, .sunday]))
            == .relative(.init(time: .init(hour: 7, minute: 30), repeats: .weekly([.sunday, .monday, .thursday]))))
        #expect(throws: AlarmError.self) { try AlarmKitRung.schedule(for: .periodic(every: .minutes(2), from: nil, until: .never)) }
        #expect(throws: AlarmError.self) {
            try AlarmKitRung.configuration(for: Self.scheduled(.every("p", .minutes(2)).ringsUntilStopped()), sound: .system, placement: .standard)
        }
        let pairs: [(Weekday, Locale.Weekday)] = [(.sunday, .sunday), (.monday, .monday), (.tuesday, .tuesday), (.wednesday, .wednesday),
                                                  (.thursday, .thursday), (.friday, .friday), (.saturday, .saturday)]
        for (day, locale) in pairs { #expect(AlarmKitRung.localeWeekday(day) == locale) }
        // The assembled configurations build for every non-periodic kind.
        for alarm in [ZTronLiveActivitiesCore.Alarm.countdown("c", .minutes(5)), .at("f", Self.now.addingTimeInterval(3600)),
                      .at("w", hour: 6, minute: 0).weekly(.friday), .at("o", hour: 6, minute: 0)] {
            _ = try AlarmKitRung.configuration(for: Self.scheduled(alarm.ringsUntilStopped()), sound: .system, placement: .standard)
        }
    }

    @available(iOS 26.0, *)
    @Test func attributesCarryTitleStopButtonMetadataAndTint() {
        let alarm = Self.scheduled(.countdown("ak", .minutes(5)).titled("Pasta").subtitled("al dente").artwork("cover").ringsUntilStopped())
        let attributes = AlarmKitRung.attributes(for: alarm)
        #expect(String(localized: attributes.presentation.alert.title) == "Pasta")
        // `Alert.stopButton` is built per §7.2 but not read: the 26.4 SDK deprecates the getter (Appendix C-18).
        #expect(attributes.presentation.alert.secondaryButton == nil && attributes.presentation.alert.secondaryButtonBehavior == nil)
        #expect(attributes.presentation.paused == nil)
        #expect(attributes.presentation.countdown.map { String(localized: $0.title) } == "Pasta")
        #expect(attributes.metadata == ZTronAlarmMetadata(alarmID: "ak", title: "Pasta", subtitle: "al dente", artworkName: "cover"))
        #expect(attributes.tintColor == .orange)
        // Scheduled alarms carry no countdown presentation (Appendix C-18).
        #expect(AlarmKitRung.attributes(for: Self.scheduled(.at("f", Self.now).ringsUntilStopped())).presentation.countdown == nil)
        #expect(AlarmKitRung.attributes(for: Self.scheduled(.at("w", hour: 7, minute: 0).ringsUntilStopped())).presentation.countdown == nil)
    }

    @available(iOS 26.0, *)
    @Test func soundFollowsRow4_4A() {
        #expect(AlarmKitRung.librarySoundsHonoured == false)
        #expect(AlarmKitRung.sound(for: .system, placement: .standard) == .default)
        #expect(AlarmKitRung.sound(for: Self.pcmAsset, placement: .standard) == .default)
        #expect(AlarmKitRung.sound(for: Self.bundledAsset, placement: .standard) == .named("chime.caf"))
        #expect(AlarmKitRung.soundName(for: Self.pcmAsset, placement: .librarySounds) == "ztron-0123456789abcdef.caf")
        #expect(AlarmKitRung.soundName(for: Self.pcmAsset, placement: .librarySoundsWithoutExtension) == "ztron-0123456789abcdef")
        #expect(AlarmKitRung.sound(for: Self.pcmAsset, placement: .librarySounds) == .named("ztron-0123456789abcdef.caf"))
        // The probe placements fall back to the rule when there is no Library/Sounds file (`.system`).
        #expect(AlarmKitRung.sound(for: .system, placement: .librarySounds) == .default)
        #expect(AlarmKitRung.sound(for: .system, placement: .librarySoundsWithoutExtension) == .default)
        let line = AlarmKitRung.describe(Self.scheduled(.countdown("ak", .minutes(5)).ringsUntilStopped()), soundName: "x.caf")
        #expect(line.contains(AlarmID("ak").alarmKitUUID.uuidString) && line.contains("countdown 300.0 s") && line.contains("named(\"x.caf\")"))
        #expect(AlarmKitRung.describe(Self.scheduled(.at("w", hour: 7, minute: 5).weekly(.monday).ringsUntilStopped()), soundName: nil)
            .hasSuffix("relative 7:5 weekly [2] sound default"))
    }

    @available(iOS 26.0, *)
    @Test func errorsAndStatesTranslate() {
        #expect(AlarmKitRung.translate(AlarmManager.AlarmError.maximumLimitReached) == .alarmLimitReached)
        #expect(AlarmKitRung.translate(AlarmError.pastDate(Self.now)) == .pastDate(Self.now))
        let foreign = NSError(domain: "com.apple.alarmkit.test", code: 7, userInfo: [NSLocalizedDescriptionKey: "Alarm not found"])
        guard case .backend(let message) = AlarmKitRung.translate(foreign) else { Issue.record("expected .backend"); return }
        #expect(message.contains("com.apple.alarmkit.test") && message.contains("7"))
        #expect(AlarmKitRung.isMissingAlarm(foreign))
        #expect(AlarmKitRung.isMissingAlarm(NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "No alarm with that id"])))
        #expect(AlarmKitRung.isMissingAlarm(NSError(domain: "com.apple.AlarmKit.Alarm", code: 0)))
        #expect(AlarmKitRung.isMissingAlarm(NSError(domain: "com.apple.AlarmKit.Alarm", code: 1)) == false)
        #expect(AlarmKitRung.isMissingAlarm(AlarmManager.AlarmError.maximumLimitReached) == false)
        #expect(AlarmKitRung.isMissingAlarm(NSError(domain: "x", code: 1)) == false)
        #expect(AlarmKitRung.status(.notDetermined) == .notDetermined)
        #expect(AlarmKitRung.status(.denied) == .denied)
        #expect(AlarmKitRung.status(.authorized) == .authorized)
    }

    @available(iOS 26.0, *)
    @Test func snapshotsDiffIntoScheduledAlertingAndRemoved() throws {
        let a = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        let b = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000B"))
        let c = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000C"))
        #expect(AlarmKitRung.diff(previous: [:], current: [:]).isEmpty)
        // The first snapshot is a diff against nothing: every alarm is new, an alerting one also alerts.
        #expect(AlarmKitRung.diff(previous: [:], current: [a: .countdown, b: .alerting]) == [.scheduled(a), .scheduled(b), .alerting(b)])
        // Entering `.alerting` reports once; staying there does not.
        #expect(AlarmKitRung.diff(previous: [a: .countdown], current: [a: .alerting]) == [.alerting(a)])
        #expect(AlarmKitRung.diff(previous: [a: .alerting], current: [a: .alerting]).isEmpty)
        #expect(AlarmKitRung.diff(previous: [a: .alerting], current: [a: .scheduled]).isEmpty)
        // Disappearance is `.removed`; order is by UUID, then scheduled < alerting < removed.
        #expect(AlarmKitRung.diff(previous: [a: .alerting, b: .scheduled], current: [c: .alerting]) == [.removed(a), .removed(b), .scheduled(c), .alerting(c)])
        #expect(AlarmKitRung.diff(previous: [c: .scheduled], current: [a: .scheduled, c: .scheduled]) == [.scheduled(a)])
        #expect(AlarmKitRung.Change.removed(a).uuid == a && AlarmKitRung.Change.alerting(b).uuid == b)
    }
}

/// The rung's state container (Appendix C-17), on every leg: the map round-trips through its file, prunes by date,
/// ignores foreign UUIDs, and carries the probe seam.
@Suite struct AlarmKitIDStoreTests {
    @Test func mapPersistsAndPrunesByDate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-akids-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AlarmKitIDStore(storageURL: root)
        #expect(store.url.path.hasSuffix("/Library/Application Support/ZTronLiveActivities/alarmkit-ids.json"))
        let pasta = AlarmID("pasta"), tea = AlarmID("tea")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        try await store.record(pasta.alarmKitUUID, id: pasta, at: t0)
        try await store.record(tea.alarmKitUUID, id: tea, at: t0.addingTimeInterval(10))
        #expect(await store.id(for: pasta.alarmKitUUID) == pasta)
        #expect(await store.id(for: UUID()) == nil)
        #expect(await store.ids(for: [pasta.alarmKitUUID, UUID(), tea.alarmKitUUID]) == [pasta, tea])
        #expect(await store.entries().map(\.entry.id) == [pasta, tea])
        #expect(FileManager.default.fileExists(atPath: store.url.path))

        // A second store over the same file reads the map back.
        let reread = AlarmKitIDStore(storageURL: root)
        #expect(await reread.ids(for: [pasta.alarmKitUUID, tea.alarmKitUUID]) == [pasta, tea])

        // Forgetting by a date before the entry keeps it (the replacement's new alarm); at or after drops it.
        #expect(await store.forget(tea.alarmKitUUID, recordedBy: t0) == nil)
        #expect(await store.id(for: tea.alarmKitUUID) == tea)
        #expect(await store.forget(tea.alarmKitUUID, recordedBy: t0.addingTimeInterval(10)) == tea)
        #expect(await store.forget(tea.alarmKitUUID, recordedBy: .distantFuture) == nil)
        #expect(await store.id(for: tea.alarmKitUUID) == nil)
        #expect(await AlarmKitIDStore(storageURL: root).ids(for: [pasta.alarmKitUUID, tea.alarmKitUUID]) == [pasta])

        // Re-recording replaces the entry's date.
        try await store.record(pasta.alarmKitUUID, id: pasta, at: t0.addingTimeInterval(20))
        #expect(await store.forget(pasta.alarmKitUUID, recordedBy: t0.addingTimeInterval(19)) == nil)
        #expect(await store.entries().first?.entry.recordedAt == t0.addingTimeInterval(20))

        #expect(await store.soundPlacement == .standard)
        #expect(await store.lastScheduledConfiguration == nil)
        await store.overrideSound(.librarySoundsWithoutExtension)
        await store.noteScheduled("line")
        #expect(await store.soundPlacement == .librarySoundsWithoutExtension)
        #expect(await store.lastScheduledConfiguration == "line")
    }

    @Test func unreadableOrNewerFilesReadAsEmpty() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-akids-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AlarmKitIDStore(storageURL: root)
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        #expect(await store.entries().isEmpty)
        let newer = AlarmKitIDStore(storageURL: root)
        try Data(#"{"version": 2, "entries": {"00000000-0000-0000-0000-000000000001": {"id": "x", "recordedAt": 1}}}"#.utf8).write(to: store.url)
        #expect(await newer.entries().isEmpty)
        // A write into an unwritable place is `.backend`.
        let blocked = AlarmKitIDStore(storageURL: URL(fileURLWithPath: "/dev/null/nowhere"))
        await #expect(throws: AlarmError.self) { try await blocked.record(UUID(), id: "x", at: Date()) }
    }
}

private extension Authorization {
    /// Everything unavailable: the ladder's `delivery` reads only `timeSensitive` for rung D.
    static let unavailableEverywhere = Authorization(notifications: .unavailable, timeSensitive: .unavailable, criticalAlerts: .unavailable,
                                    alarms: .unavailable, liveActivities: .unavailable, focusStatus: .unavailable)
}
#endif
