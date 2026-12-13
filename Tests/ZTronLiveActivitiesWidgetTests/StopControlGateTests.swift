#if os(iOS)
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore
@testable import ZTronLiveActivitiesWidget

/// T-AVL-1, the `Button(intent:)` row (SPEC §8.7, §8.5, Appendix C-25): the 17+ intent button and the 16.x link render
/// on any runtime through `StopControl`'s `prefersIntent` seam; without a scheme the 16.x branch draws nothing; a done
/// alarm has no Stop at all.
@MainActor
@Suite struct StopControlGateTests {
    nonisolated static let now = Date()

    static func snapshot(_ phase: ActivityPhase, stopURL: URL?) -> ActivitySnapshot {
        ActivitySnapshot(alarmID: "tea", title: "Tea", subtitle: "", artworkName: nil, phase: phase, isStale: false, stopURL: stopURL)
    }

    static func render<V: View>(_ view: V) -> CGImage? {
        guard #available(iOS 16.0, *) else { return nil }
        let renderer = ImageRenderer(content: view.frame(width: 120))
        renderer.scale = 2
        return renderer.cgImage
    }

    @Test func gate_stopButton_17_intentBranchRenders() throws {
        guard #available(iOS 17.0, *) else { return }
        let counting = Self.snapshot(.counting(start: Self.now, fire: Self.now.addingTimeInterval(60)), stopURL: nil)
        for compact in [false, true] {
            let image = try #require(Self.render(StopControl(snapshot: counting, accent: .orange, compact: compact, prefersIntent: true)))
            #expect(image.width > 0 && image.height > 0, "compact \(compact)")
        }
        #expect(StopControl.platformHasIntents)
        #expect(StopControl(snapshot: counting, accent: .orange, compact: false).prefersIntent)
    }

    @Test func gate_stopButton_17_fallback_linkRendersWithASchemeAndNothingWithout() throws {
        guard #available(iOS 16.0, *) else { return }
        let url = try #require(URL(string: "demo://ztron-alarm/stop/tea"))
        let linked = Self.snapshot(.counting(start: Self.now, fire: Self.now.addingTimeInterval(60)), stopURL: url)
        for compact in [false, true] {
            let image = try #require(Self.render(StopControl(snapshot: linked, accent: .orange, compact: compact, prefersIntent: false)))
            #expect(image.width > 0 && image.height > 0, "compact \(compact)")
        }
        let unlinked = Self.snapshot(.counting(start: Self.now, fire: Self.now.addingTimeInterval(60)), stopURL: nil)
        #expect(Self.render(StopControl(snapshot: unlinked, accent: .orange, compact: false, prefersIntent: false)) == nil)
        let done = Self.snapshot(.finished(at: Self.now), stopURL: url)
        #expect(Self.render(StopControl(snapshot: done, accent: .orange, compact: false, prefersIntent: false)) == nil)
        #expect(Self.render(StopControl(snapshot: done, accent: .orange, compact: false, prefersIntent: true)) == nil)
        if #available(iOS 17.0, *) {
            #expect(StopControl.platformHasIntents)
        } else {
            #expect(StopControl.platformHasIntents == false)
        }
    }
}
#endif
