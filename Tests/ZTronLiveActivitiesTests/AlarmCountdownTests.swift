#if os(iOS)
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-UI-4 (R-11, SPEC §9.2, §9.3): `AlarmCountdown` renders through `ImageRenderer` in both branches (16+ timer
/// interval, the forced 15 `.timer` style), in its "Ringing", "Done" and idle states, and with `showingHours()` on both
/// sides of the hour boundary; the ticket → phase mapping is pure. The live following of events is `ModifiersUITests`.
@MainActor
@Suite struct AlarmCountdownTests {
    nonisolated static let now = Date()

    /// Renders at 2× inside a 240 pt column; `nil` when SwiftUI produced nothing or below iOS 16 (no `ImageRenderer`).
    static func render<V: View>(_ view: V, width: CGFloat = 240) -> CGImage? {
        guard #available(iOS 16.0, *) else { return nil }
        let renderer = ImageRenderer(content: view.frame(width: width))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        renderer.scale = 2
        return renderer.cgImage
    }

    static func rendersIfPossible<V: View>(_ view: V, _ comment: Comment) throws {
        guard #available(iOS 16.0, *) else { return }
        let image = try #require(Self.render(view), comment)
        #expect(image.width == 480 && image.height > 0, comment)
    }

    @Test func countingRendersInBothBranches() throws {
        let phase = AlarmCountdown.Phase.counting(start: Self.now, fire: Self.now.addingTimeInterval(90))
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: phase), "16+ timer interval")
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: phase).usingTimerInterval(false), "15 timer style")
        try Self.rendersIfPossible(CountdownLabel(phase: phase, showsHours: false, usesTimerInterval: true), "label 16+")
        try Self.rendersIfPossible(CountdownLabel(phase: phase, showsHours: false, usesTimerInterval: false), "label 15")
        // A reversed range never traps.
        let reversed = AlarmCountdown.Phase.counting(start: Self.now.addingTimeInterval(10), fire: Self.now)
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: reversed), "reversed")
    }

    @Test func wordsRenderForRingingDoneAndIdle() throws {
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: .ringing), "Ringing")
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: .done), "Done")
        try Self.rendersIfPossible(AlarmCountdown("t", fixed: .idle), "idle")
        try Self.rendersIfPossible(AlarmCountdown("t"), "following, before any ticket")
    }

    @Test func showingHoursRendersOnBothSidesOfTheHour() throws {
        for (seconds, name) in [(1_800.0, "under an hour: 0: prefix now"), (7_200, "over an hour: prefix at the boundary")] {
            let phase = AlarmCountdown.Phase.counting(start: Self.now, fire: Self.now.addingTimeInterval(seconds))
            try Self.rendersIfPossible(AlarmCountdown("t", fixed: phase).showingHours(), Comment(rawValue: name))
            try Self.rendersIfPossible(AlarmCountdown("t", fixed: phase).showingHours().usingTimerInterval(false), Comment(rawValue: name + " (15)"))
        }
    }

    @Test func phaseFollowsTheTicket() {
        #expect(AlarmCountdown.phase(for: nil) == .idle)
        let delivery = Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false,
                                breaksThroughFocus: false, customSoundInBackground: false, timeoutEnforced: true,
                                precision: .seconds(1), burstCount: 0, materializedOccurrences: 0)
        let fire = Self.now.addingTimeInterval(60)
        let counting = AlarmTicket(id: "t", alarm: .countdown("t", .minutes(1)), delivery: delivery, scheduledAt: Self.now,
                                   nextFireDate: fire, occurrences: [fire], liveActivityID: nil)
        #expect(AlarmCountdown.phase(for: counting) == .counting(start: Self.now, fire: fire))
        let ringing = AlarmTicket(id: "t", alarm: .countdown("t", .minutes(1)), delivery: delivery, scheduledAt: Self.now,
                                  nextFireDate: nil, occurrences: [], liveActivityID: nil)
        #expect(AlarmCountdown.phase(for: ringing) == .ringing)
    }
}
#endif
