import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-REG-1 (SPEC R-19, §4.6): round trip of every `ScheduledAlarm` field, atomic writes, incompatible versions.
@Suite struct RegistryTests {
    static let t0 = Harness.t0

    static func sample() -> [ScheduledAlarm] {
        let fire = t0.addingTimeInterval(600.5)
        let pcm = Alarm.countdown("pcm", .minutes(10)).titled("Pasta").subtitled("al dente").sound(Harness.pcm())
            .ringsUntilStopped(timeout: .seconds(45)).liveActivity().artwork("pot")
        let file = Alarm.at("file", fire).sound(.file(URL(fileURLWithPath: "/tmp/ring.wav"))).ringsOnce()
        let bundled = Alarm.at("bundled", hour: 7, minute: 30).weekly(.monday, .wednesday).sound(.bundled("ding.caf"))
        let periodic = Alarm.every("periodic", .minutes(5)).starting(at: t0).occurrences(6)
        return [
            ScheduledAlarm(alarm: pcm, asset: Build.asset, scheduledAt: t0,
                           delivery: Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: Build.asset, burstCount: 2, materialized: 1),
                           occurrences: [Build.occurrence(fire, 1, ["ztron.pcm.1.0", "ztron.pcm.1.1"], fired: true)],
                           liveActivityID: "activity-7", alarmKitID: nil, keepAlive: true, criticalAlerts: false),
            ScheduledAlarm(alarm: file, asset: Build.asset, scheduledAt: t0,
                           delivery: Ladder.delivery(rung: .alarmKit, authorization: .nothing, asset: Build.asset, burstCount: 0, materialized: 1),
                           occurrences: [Build.occurrence(fire, 1)], liveActivityID: nil, alarmKitID: file.id.alarmKitUUID,
                           keepAlive: false, criticalAlerts: true),
            Build.scheduled(bundled, rung: .criticalNotification, asset: Build.bundledAsset, authorization: .criticalOnly, critical: true),
            Build.scheduled(periodic, rung: .inProcessOnly),
            Build.scheduled(.at("system", hour: 23, minute: 59), rung: .privateClock),
        ]
    }

    @Test func roundTripsEveryField() throws {
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            #expect(store.url.path == root.appendingPathComponent("Library/Application Support/ZTronLiveActivities/registry.json").path)
            let registry = Registry(alarms: Self.sample())
            try store.save(registry)
            let loaded = store.load()
            #expect(loaded.failure == nil)
            #expect(loaded.registry == registry)
            #expect(loaded.registry.version == 1 && Registry.version == 1)
            let alarms = loaded.registry.alarms
            #expect(alarms[0].alarm.sound == .prepared(Build.asset) && alarms[0].soundOrigin == .prepared)
            #expect(alarms[0].alarm.title == "Pasta" && alarms[0].alarm.subtitle == "al dente" && alarms[0].alarm.artworkName == "pot")
            #expect(alarms[0].alarm.ringing == .untilStopped(timeout: .seconds(45)) && alarms[0].alarm.wantsLiveActivity)
            #expect(alarms[0].occurrences[0].fired && alarms[0].occurrences[0].requestIdentifiers.count == 2)
            #expect(alarms[0].liveActivityID == "activity-7" && alarms[0].keepAlive && !alarms[0].criticalAlerts)
            #expect(alarms[1].alarm.sound == .file(URL(fileURLWithPath: "/tmp/ring.wav")) && alarms[1].alarmKitID == AlarmID("file").alarmKitUUID)
            #expect(alarms[1].criticalAlerts && alarms[1].delivery.rung == .alarmKit)
            #expect(alarms[2].alarm.sound == .bundled("ding.caf") && alarms[2].alarm.schedule == .clock(hour: 7, minute: 30, repeatsOn: [.monday, .wednesday]))
            #expect(alarms[3].alarm.schedule == .periodic(every: .minutes(5), from: Self.t0, until: .count(6)) && alarms[3].occurrences.count == 6)
            #expect(alarms[4].delivery.precision == .minutes(1))
            #expect(alarms.map(\.alarm) == Self.sample().map(\.alarm))
        }
    }

    @Test func missingFileIsTheEmptyRegistry() throws {
        try withTemporaryDirectory { root in
            let loaded = RegistryStore(storageURL: root).load()
            #expect(loaded.registry == Registry() && loaded.failure == nil)
            #expect(Registry().alarms.isEmpty && Registry().version == 1)
        }
    }

    @Test func newerMajorVersionIsIncompatible() throws {
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"version": 2, "alarms": [{"unknown": true}]}"#.utf8).write(to: store.url)
            let loaded = store.load()
            #expect(loaded.registry == Registry() && loaded.failure == .registryIncompatible(version: 2))
            try Data(#"{"version": 0, "alarms": []}"#.utf8).write(to: store.url)
            #expect(store.load().failure == nil && store.load().registry.version == 0)
        }
    }

    @Test func unreadableFileIsABackendFailure() throws {
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x5A, count: 64).write(to: store.url)
            let junk = store.load()
            #expect(junk.registry == Registry())
            guard case .backend(let text)? = junk.failure else { Issue.record("expected backend, got \(String(describing: junk.failure))"); return }
            #expect(text.hasPrefix("reading the registry: "))
            try Data(#"{"version": 1, "alarms": [{"id": 3}]}"#.utf8).write(to: store.url)
            guard case .backend? = store.load().failure else { Issue.record("a malformed alarm must be a backend failure"); return }
        }
    }

    @Test func writesAreAtomicAndDeterministic() throws {
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            let first = Registry(alarms: Array(Self.sample().prefix(2)))
            try store.save(first)
            #expect(try RegistryStore.encoder().encode(first) == RegistryStore.encoder().encode(first))
            #expect(try RegistryStore.encoder().encode(first) == Data(contentsOf: store.url))
            let folder = store.url.deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            let description = expectBackend { try store.save(Registry(alarms: Self.sample())) }
            #expect(description?.hasPrefix("writing the registry: ") == true)
            #expect(store.load().registry == first)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["registry.json"])
        }
    }

    @Test func saveFailsWhenTheParentIsAFile() throws {
        try withTemporaryDirectory { root in
            let store = RegistryStore(storageURL: root)
            let parent = store.url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not a folder".utf8).write(to: parent)
            #expect(expectBackend { try store.save(Registry()) }?.hasPrefix("writing the registry: ") == true)
        }
    }

    @Test func sentinelIsDocumented() {
        #expect(RegistryStore.sentinelID == AlarmID("ztron.registry"))
        #expect(RegistryStore(storageURL: URL(fileURLWithPath: "/a")) == RegistryStore(storageURL: URL(fileURLWithPath: "/a")))
    }
}
