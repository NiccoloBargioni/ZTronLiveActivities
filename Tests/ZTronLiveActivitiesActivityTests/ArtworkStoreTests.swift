#if os(iOS)
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// T-ACT-3 (R-28), the store: a 1024×512 image lands as a 512×256 PNG, reads back capped at 512 and 256, a missing
/// name or a missing directory give `nil`, names are validated as `Alarm.artwork(_:)` keeps them.
@Suite struct ArtworkStoreTests {
    @Test func writesScaledPNGAndReadsCappedThumbnails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-art-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ArtworkStore(appGroupURL: root)
        try store.write(try TestImage.make(width: 1024, height: 512), named: "cover")

        let file = store.url(for: "cover")
        #expect(file.path.hasSuffix("/Artwork/cover.png"))
        #expect(FileManager.default.fileExists(atPath: file.path))
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        let stored = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(stored.width == 512 && stored.height == 256)

        let full = try #require(store.image(named: "cover", maxPixels: 512))
        #expect(max(full.width, full.height) == 512 && full.width == 512 && full.height == 256)
        let half = try #require(store.image(named: "cover", maxPixels: 256))
        #expect(max(half.width, half.height) == 256 && half.height == 128)
        #expect(store.image(named: "missing", maxPixels: 512) == nil)
        #expect(store.image(named: "", maxPixels: 512) == nil)
        #expect(ArtworkStore(appGroupURL: root.appendingPathComponent("absent")).image(named: "cover", maxPixels: 512) == nil)

        // A small image is stored as is; a second write replaces the first atomically and leaves no temporary file.
        try store.write(try TestImage.make(width: 100, height: 300), named: "cover")
        let replaced = try #require(store.image(named: "cover", maxPixels: 512))
        #expect(replaced.width == 100 && replaced.height == 300)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path) == ["cover.png"])
    }

    @Test func namesAreValidatedLikeTheAlarmChain() throws {
        #expect(ArtworkStore.validName("") == nil)
        #expect(ArtworkStore.validName("a/b") == nil)
        #expect(ArtworkStore.validName("cover") == "cover")
        let long = String(repeating: "n", count: 70)
        #expect(ArtworkStore.validName(long) == String(repeating: "n", count: 64))
        #expect(ArtworkStore.validName(long) == Alarm.countdown("x", .minutes(1)).artwork(long).artworkName)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-art-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ArtworkStore(appGroupURL: root)
        let image = try TestImage.make(width: 8, height: 8)
        for bad in ["", "a/b", "/"] {
            let error = #expect(throws: AlarmError.self) { try store.write(image, named: bad) }
            guard case .backend? = error else {
                Issue.record("expected .backend for \(bad), got \(String(describing: error))")
                continue
            }
        }
        #expect(!FileManager.default.fileExists(atPath: store.directory.path))
    }

    @Test func scalingKeepsTheAspectAndTheCap() throws {
        let tall = try ArtworkStore.scaled(try TestImage.make(width: 300, height: 1500), longestSide: 512)
        #expect(tall.height == 512 && tall.width == 102)
        let square = try ArtworkStore.scaled(try TestImage.make(width: 2048, height: 2048), longestSide: 512)
        #expect(square.width == 512 && square.height == 512)
        let small = try TestImage.make(width: 40, height: 20)
        #expect(try ArtworkStore.scaled(small, longestSide: 512) === small)
    }

    @Test func mainStoreNeedsTheInfoPlistKey() {
        // The test bundle declares no `ZTronLiveActivitiesAppGroup`: the widget side has nothing to read and never crashes.
        #expect(Bundle.main.infoDictionary?[ArtworkStore.appGroupKey] == nil)
        #expect(ArtworkStore.main == nil)
    }

    /// `ArtworkStore.main` is `resolve(Bundle.main.infoDictionary)`: the key names the group, the container lookup gives
    /// the folder; no dictionary, no key or no container give `nil`.
    @Test func theProcessStoreIsResolvedFromTheInfoDictionary() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-group", isDirectory: true)
        let key = ArtworkStore.appGroupKey
        #expect(ArtworkStore.resolve(nil) { _ in folder } == nil)
        #expect(ArtworkStore.resolve(["NSOther": "group.x"]) { _ in folder } == nil)
        #expect(ArtworkStore.resolve([key: 42]) { _ in folder } == nil)
        #expect(ArtworkStore.resolve([key: "group.x"]) { _ in nil } == nil)
        var asked: [String] = []
        let store = ArtworkStore.resolve([key: "group.x"]) { group in
            asked.append(group)
            return folder
        }
        #expect(store == ArtworkStore(appGroupURL: folder) && asked == ["group.x"])
        // The system lookup answers for an undeclared group as the platform sees fit; it must simply not trap.
        _ = ArtworkStore.resolve([key: "group.com.ztron.liveactivities.undeclared"])
    }

    /// `ActivitySnapshot.artwork(maxPixels:)` reads `ArtworkStore.main`; the same read from a given store decodes the
    /// stored PNG with the cap, and is `nil` without a name or without a store (R-28).
    @Test func snapshotArtworkReadsTheStoreItIsGiven() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-art-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ArtworkStore(appGroupURL: root)
        try store.write(try TestImage.make(width: 64, height: 32), named: "cover")
        func snapshot(_ artwork: String?) -> ActivitySnapshot {
            ActivitySnapshot(alarmID: "art", title: "Art", subtitle: "", artworkName: artwork, phase: .finished(at: Date()),
                             isStale: false, stopURL: nil)
        }
        let image = try #require(snapshot("cover").artwork(maxPixels: 16, in: store))
        #expect(image.width == 16 && image.height == 8)
        #expect(snapshot("cover").artwork(maxPixels: 16, in: nil) == nil)
        #expect(snapshot(nil).artwork(maxPixels: 16, in: store) == nil)
        #expect(snapshot("missing").artwork(maxPixels: 16, in: store) == nil)
        #expect(snapshot("cover").artwork() == nil, "no App Group in this process's Info.plist")
    }

    /// Every failing step of `write` throws `.backend` and leaves no temporary file (R-28: never a trap): a file where
    /// the group folder should be (no `Artwork` folder can be made), a read-only `Artwork` folder (no PNG can be
    /// written), a directory where the PNG should land (`rename` refuses to replace it).
    @Test func failingWritesThrowBackend() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ztron-art-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let readOnly = ArtworkStore(appGroupURL: root.appendingPathComponent("read-only", isDirectory: true))
        defer {
            try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.directory.path)
            try? manager.removeItem(at: root)
        }
        let image = try TestImage.make(width: 8, height: 8)
        func expectBackend(_ store: ArtworkStore, _ comment: Comment) {
            let error = #expect(throws: AlarmError.self, comment) { try store.write(image, named: "cover") }
            guard case .backend? = error else {
                Issue.record("expected .backend, got \(String(describing: error))")
                return
            }
        }

        let file = root.appendingPathComponent("group-file")
        try Data("not a folder".utf8).write(to: file)
        expectBackend(ArtworkStore(appGroupURL: file), "no Artwork folder under a file")

        try manager.createDirectory(at: readOnly.directory, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.directory.path)
        expectBackend(readOnly, "a read-only Artwork folder")
        #expect(try manager.contentsOfDirectory(atPath: readOnly.directory.path).isEmpty)

        let blocked = ArtworkStore(appGroupURL: root.appendingPathComponent("blocked", isDirectory: true))
        try manager.createDirectory(at: blocked.url(for: "cover"), withIntermediateDirectories: true)
        expectBackend(blocked, "a directory in the way of the PNG")
        #expect(try manager.contentsOfDirectory(atPath: blocked.directory.path) == ["cover.png"])
        #expect(blocked.image(named: "cover", maxPixels: 512) == nil)
    }
}
#endif
