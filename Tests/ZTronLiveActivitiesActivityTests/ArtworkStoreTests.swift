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
}
#endif
