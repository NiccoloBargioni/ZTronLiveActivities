#if os(iOS)
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore
@testable import ZTronLiveActivitiesWidget

/// T-WDG-1 and T-WDG-2 (R-09, R-27): `ImageRenderer` renders the default presentation's lock screen for every phase in
/// light and dark, with and without artwork and subtitle, and every one of the eight island regions for a counting
/// snapshot. The island itself only exists inside WidgetKit; its regions are the views `Regions.island` assembles.
@MainActor
@Suite struct PresentationRenderTests {
    // Test arguments are read outside the main actor; both values are immutable and Sendable.
    nonisolated static let now = Date()
    nonisolated static let phases: [ActivityPhase] = [
        .counting(start: now.addingTimeInterval(-60), fire: now.addingTimeInterval(240)),
        .ringing(since: now),
        .finished(at: now),
        .waiting(next: now.addingTimeInterval(30), interval: .seconds(45), occurrence: 2, total: 8),
        .waiting(next: now.addingTimeInterval(30), interval: .seconds(45), occurrence: 2, total: nil),
        .paused(remaining: .seconds(3_725)),
    ]

    static func snapshot(_ phase: ActivityPhase, artwork: String? = nil, subtitle: String = "al dente", stale: Bool = false,
                         stopURL: URL? = URL(string: "demo://ztron-alarm/stop/tea")) -> ActivitySnapshot {
        ActivitySnapshot(alarmID: "tea", title: "Tea", subtitle: subtitle, artworkName: artwork, phase: phase, isStale: stale,
                         stopURL: stopURL)
    }

    /// Renders at 2× inside a 360 pt column; `nil` when SwiftUI produced nothing.
    static func render<V: View>(_ view: V, width: CGFloat = 360, scheme: ColorScheme = .light) -> CGImage? {
        guard #available(iOS 16.0, *) else { return nil }
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme).frame(width: width))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        renderer.scale = 2
        return renderer.cgImage
    }

    @Test(arguments: phases, [ColorScheme.light, .dark])
    func lockScreenRendersEveryPhaseInBothSchemes(phase: ActivityPhase, scheme: ColorScheme) throws {
        for (presentation, artwork, subtitle) in [
            (CountdownPresentation(), "cover", "al dente"),
            (CountdownPresentation().hidingArtwork().hidingSubtitle(), nil, ""),
            (CountdownPresentation().accented(.blue), nil, "al dente"),
        ] as [(CountdownPresentation, String?, String)] {
            for stale in [false, true] {
                let snapshot = Self.snapshot(phase, artwork: artwork, subtitle: subtitle, stale: stale)
                let image = try #require(Self.render(presentation.lockScreen(snapshot), scheme: scheme))
                #expect(image.width == 720, "\(phase) \(scheme) stale \(stale)")
                #expect(image.height >= 80 && image.height <= 600, "\(phase) height \(image.height)")
            }
        }
    }

    @Test func lockScreenWithoutAStopAffordanceStillRenders() throws {
        let snapshot = Self.snapshot(.counting(start: Self.now, fire: Self.now.addingTimeInterval(60)), stopURL: nil)
        let image = try #require(Self.render(CountdownPresentation().lockScreen(snapshot)))
        #expect(image.width == 720 && image.height >= 80)
    }

    @Test func everyIslandRegionRendersForACountingSnapshot() throws {
        let presentation = CountdownPresentation()
        let snapshot = Self.snapshot(.counting(start: Self.now, fire: Self.now.addingTimeInterval(600)), artwork: "cover")
        let regions: [(String, CGImage?)] = [
            ("expandedLeading", Self.render(presentation.expandedLeading(snapshot), width: 60)),
            ("expandedTrailing", Self.render(presentation.expandedTrailing(snapshot), width: 60)),
            ("expandedCenter", Self.render(presentation.expandedCenter(snapshot), width: 200)),
            ("expandedBottom", Self.render(presentation.expandedBottom(snapshot), width: 300)),
            ("compactLeading", Self.render(presentation.compactLeading(snapshot), width: 30)),
            ("compactTrailing", Self.render(presentation.compactTrailing(snapshot), width: 60)),
            ("minimal", Self.render(presentation.minimal(snapshot), width: 30)),
            ("lockScreen", Self.render(presentation.lockScreen(snapshot))),
        ]
        for (name, image) in regions {
            let rendered = try #require(image, "\(name) rendered nothing")
            #expect(rendered.width > 0 && rendered.height > 0, "\(name) is \(rendered.width)×\(rendered.height)")
        }
        #expect(presentation.keylineTint == .orange)
        #expect(CountdownPresentation().accented(.red).hidingArtwork().keylineTint == .red)
    }

    @Test(arguments: phases) func islandRegionsNeverCrashOnAnyPhase(phase: ActivityPhase) {
        let presentation = CountdownPresentation().hidingArtwork()
        for stale in [false, true] {
            let snapshot = Self.snapshot(phase, stale: stale)
            // Absent regions (a finished alarm has no Stop) render to nil by design; the call itself must be total.
            _ = Self.render(presentation.expandedLeading(snapshot), width: 60)
            _ = Self.render(presentation.expandedTrailing(snapshot), width: 60)
            _ = Self.render(presentation.compactLeading(snapshot), width: 30)
            let center = Self.render(presentation.expandedCenter(snapshot), width: 200)
            let bottom = Self.render(presentation.expandedBottom(snapshot), width: 300)
            let trailing = Self.render(presentation.compactTrailing(snapshot), width: 60)
            let minimal = Self.render(presentation.minimal(snapshot), width: 30)
            #expect(center != nil && bottom != nil && trailing != nil && minimal != nil, "\(phase) stale \(stale)")
        }
    }

    @Test func artworkViewDrawsAStoredImage() throws {
        let image = try TestImage.make(width: 300, height: 200)
        let rendered = try #require(Self.render(Artwork(image: image, title: "Tea", side: 56, radius: 12), width: 56))
        #expect(rendered.width == 112 && rendered.height == 112)
        let timesUp = try #require(Self.render(TimesUpBanner(accent: .orange, pulsing: true), width: 200))
        #expect(timesUp.width > 0)
    }

    @Test func displayFollowsStalenessRules() {
        let counting = ActivityPhase.counting(start: Self.now, fire: Self.now.addingTimeInterval(10))
        #expect(CountdownDisplay(Self.snapshot(counting)) == .counting(start: Self.now, fire: Self.now.addingTimeInterval(10)))
        #expect(CountdownDisplay(Self.snapshot(counting, stale: true)) == .timesUp(pulsing: false))
        #expect(CountdownDisplay(Self.snapshot(.ringing(since: Self.now))) == .timesUp(pulsing: true))
        #expect(CountdownDisplay(Self.snapshot(.ringing(since: Self.now), stale: true)) == .timesUp(pulsing: false))
        #expect(CountdownDisplay(Self.snapshot(.finished(at: Self.now))) == .done)
        #expect(CountdownDisplay(Self.snapshot(.finished(at: Self.now))).showsStop == false)
        #expect(CountdownDisplay(Self.snapshot(counting)).showsStop)
        // A reversed range never traps.
        let reversed = CountdownDisplay(Self.snapshot(.counting(start: Self.now.addingTimeInterval(10), fire: Self.now)))
        #expect(reversed.interval == Self.now ... Self.now.addingTimeInterval(10))
        let waiting = CountdownDisplay(Self.snapshot(.waiting(next: Self.now, interval: .zero, occurrence: 1, total: nil)))
        #expect(waiting.interval == Self.now.addingTimeInterval(-1) ... Self.now)
        #expect(CountdownDisplay(Self.snapshot(.paused(remaining: .seconds(5)))).interval == nil)
        #expect(CountdownText.clock(3_725) == "1:02:05" && CountdownText.clock(65) == "1:05" && CountdownText.clock(-3) == "0:00")
    }

    /// §8.2: `keylineTint` defaults to `nil` (protocol extension) for a presentation that does not declare one; the
    /// default presentation tints with its accent.
    @Test func keylineTintDefaultsToNone() {
        #expect(BarePresentation().keylineTint == nil)
        #expect(CountdownPresentation().keylineTint == .orange)
        #expect(Self.render(BarePresentation().lockScreen(Self.snapshot(.finished(at: Self.now)))) != nil)
    }
}

/// A presentation that keeps every default of §8.2 (no keyline tint), with plain generic views.
private struct BarePresentation: ActivityPresentation {
    func lockScreen(_ snapshot: ActivitySnapshot) -> some View { Text(snapshot.title) }
    func expandedLeading(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    func expandedTrailing(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    func expandedCenter(_ snapshot: ActivitySnapshot) -> some View { Text(snapshot.title) }
    func expandedBottom(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    func compactLeading(_ snapshot: ActivitySnapshot) -> some View { Image(systemName: "timer") }
    func compactTrailing(_ snapshot: ActivitySnapshot) -> some View { EmptyView() }
    func minimal(_ snapshot: ActivitySnapshot) -> some View { Image(systemName: "timer") }
}
#endif
