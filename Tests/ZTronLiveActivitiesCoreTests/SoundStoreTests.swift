import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-SND-4 (SPEC R-04, §4.4 rule 6) and the store's paths.
@Suite struct SoundStoreTests {
    @Test func pathsFollowTheSpec() {
        let store = SoundStore(storageURL: URL(fileURLWithPath: "/container", isDirectory: true))
        #expect(store.notificationDirectory.path == "/container/Library/Sounds")
        #expect(store.playbackDirectory.path == "/container/Library/Application Support/ZTronLiveActivities/Sounds")
        #expect(store.notificationFileName(for: "0123456789abcdef") == "ztron-0123456789abcdef.caf")
        #expect(store.notificationURL(for: "0123456789abcdef").path == "/container/Library/Sounds/ztron-0123456789abcdef.caf")
        #expect(store.playbackURL(for: "0123456789abcdef").path
                == "/container/Library/Application Support/ZTronLiveActivities/Sounds/0123456789abcdef.caf")
        #expect(store == SoundStore(storageURL: URL(fileURLWithPath: "/container", isDirectory: true)))
    }

    @Test func fileNamePatternsAreStrict() {
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789abcdef.caf") == "0123456789abcdef")
        #expect(SoundStore.digest(ofNotificationFile: "0123456789abcdef.caf") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789abcdef.wav") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789ABCDEF.caf") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789abcde.caf") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789abcdefg.caf") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-0123456789abcdez.caf") == nil)
        #expect(SoundStore.digest(ofNotificationFile: "ztron-default.caf") == nil)
        #expect(SoundStore.digest(ofPlaybackFile: "0123456789abcdef.caf") == "0123456789abcdef")
        #expect(SoundStore.digest(ofPlaybackFile: "ztron-0123456789abcdef.caf") == nil)
        #expect(SoundStore.digest(ofPlaybackFile: "0123456789abcdef.caf.tmp") == nil)
        #expect(SoundStore.digest(ofPlaybackFile: ".caf") == nil)
    }

    @Test func directoriesAreCreatedOnDemand() throws {
        try withSandbox { box in
            #expect(!box.store.exists(box.store.notificationDirectory))
            #expect(!box.store.exists(box.store.playbackDirectory))
            try box.store.ensureDirectories()
            try box.store.ensureDirectories()
            #expect(box.store.exists(box.store.notificationDirectory))
            #expect(box.store.exists(box.store.playbackDirectory))
            let blocked = SoundStore(storageURL: try box.writeJunk("plain-file"))
            #expect(expectBackend { try blocked.ensureDirectories() }?.hasPrefix("creating the sound folders: ") == true)
        }
    }

    @Test func gcRemovesOnlyUnreferencedPatternFiles() throws {
        try withSandbox { box in
            let kept = try SoundPipeline.prepare(.pcm(PCMTrack.mono(sampleRate: 8_000).appending([0.1, 0.2])), in: box.store)
            let dropped = try SoundPipeline.prepare(.pcm(PCMTrack.mono(sampleRate: 8_000).appending([0.3, 0.4])), in: box.store)
            let fileAsset = try SoundPipeline.prepare(.file(try box.write("f.wav", seconds: 0.1, sampleRate: 8_000)), in: box.store)
            let decoys = [
                box.store.notificationDirectory.appendingPathComponent("notes.txt"),
                box.store.notificationDirectory.appendingPathComponent("other.caf"),
                box.store.notificationDirectory.appendingPathComponent("ztron-ABCDEF0123456789.caf"),
                box.store.notificationDirectory.appendingPathComponent("ztron-\(dropped.digest).wav"),
                box.store.notificationDirectory.appendingPathComponent("\(dropped.digest).caf"),
                box.store.notificationDirectory.appendingPathComponent("ztron-\(dropped.digest).caf.tmp"),
                box.store.playbackDirectory.appendingPathComponent("ztron-\(dropped.digest).caf"),
                box.store.playbackDirectory.appendingPathComponent("\(dropped.digest).caf.tmp"),
            ]
            for decoy in decoys { try Data("decoy".utf8).write(to: decoy) }

            let removed = try box.store.removeUnreferenced(keeping: [kept.digest])
            #expect(Set(removed) == [box.store.notificationURL(for: dropped.digest), box.store.playbackURL(for: dropped.digest),
                                     box.store.notificationURL(for: fileAsset.digest)])
            #expect(box.store.exists(box.store.notificationURL(for: kept.digest)))
            #expect(box.store.exists(box.store.playbackURL(for: kept.digest)))
            #expect(!box.store.exists(box.store.notificationURL(for: dropped.digest)))
            #expect(!box.store.exists(box.store.playbackURL(for: dropped.digest)))
            #expect(decoys.allSatisfy(box.store.exists))
            let second = try box.store.removeUnreferenced(keeping: [kept.digest])
            #expect(second == [])
            let everything = try box.store.removeUnreferenced(keeping: [])
            #expect(everything == [box.store.notificationURL(for: kept.digest), box.store.playbackURL(for: kept.digest)])
            #expect(decoys.allSatisfy(box.store.exists))
        }
    }

    @Test func gcOnAMissingStoreRemovesNothing() throws {
        try withSandbox { box in
            let removed = try box.store.removeUnreferenced(keeping: ["0123456789abcdef"])
            #expect(removed == [])
            #expect(!box.store.exists(box.store.notificationDirectory))
        }
    }

    @Test func gcReportsRemovalFailures() throws {
        try withSandbox { box in
            let asset = try SoundPipeline.prepare(.pcm(PCMTrack.mono(sampleRate: 8_000).appending([0.5])), in: box.store)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: box.store.notificationDirectory.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: box.store.notificationDirectory.path) }
            let description = expectBackend { try box.store.removeUnreferenced(keeping: []) }
            #expect(description?.hasPrefix("removing ztron-\(asset.digest).caf: ") == true)
            #expect(box.store.exists(box.store.notificationURL(for: asset.digest)))
        }
    }
}
