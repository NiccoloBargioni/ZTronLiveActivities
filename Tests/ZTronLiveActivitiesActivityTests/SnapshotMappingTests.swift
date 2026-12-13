#if os(iOS)
import AlarmKit
import Foundation
import SwiftUI
import Testing
@testable import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// SPEC §8.1: the 16.2 snapshot carries every attribute and maps every engine phase; the stop link round-trips any id
/// (§8.5); the 26.0 init maps AlarmKit's three modes (it runs on the 26.4 leg only and is reported skipped here).
@Suite struct SnapshotMappingTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static var isIOS26: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
    static let phases: [ActivityPhaseSnapshot] = [
        .counting(start: now, fire: now.addingTimeInterval(300)),
        .ringing(since: now),
        .finished(at: now),
        .waiting(next: now.addingTimeInterval(60), interval: .minutes(1), occurrence: 3, total: 10),
        .waiting(next: now.addingTimeInterval(60), interval: .minutes(1), occurrence: 3, total: nil),
    ]

    @available(iOS 16.2, *)
    @Test(arguments: phases) func mapsEveryEnginePhase(phase: ActivityPhaseSnapshot) {
        let url = URL(string: "demo://ztron-alarm/stop/tea")
        let attributes = TimerActivityAttributes(alarmID: "tea", title: "Tea", subtitle: "green", artworkName: "cover",
                                                 ringing: .once, schemeStopURL: url)
        let snapshot = ActivitySnapshot(attributes: attributes, state: .init(phase: phase), isStale: true)
        #expect(snapshot.alarmID == "tea" && snapshot.title == "Tea" && snapshot.subtitle == "green")
        #expect(snapshot.artworkName == "cover" && snapshot.isStale && snapshot.stopURL == url)
        #expect(snapshot.phase == ActivityPhase(phase))
        switch (phase, snapshot.phase) {
        case (.counting(let s, let f), .counting(let start, let fire)): #expect(s == start && f == fire)
        case (.ringing(let s), .ringing(let since)): #expect(s == since)
        case (.finished(let a), .finished(let at)): #expect(a == at)
        case (.waiting(let n, let i, let o, let t), .waiting(let next, let interval, let occurrence, let total)):
            #expect(n == next && i == interval && o == occurrence && t == total)
        default: Issue.record("\(phase) mapped to \(snapshot.phase)")
        }
        // No App Group in the test bundle: the artwork is nil, never a crash.
        #expect(snapshot.artwork() == nil)
        #expect(ActivitySnapshot(attributes: attributes, state: .init(phase: phase), isStale: false).isStale == false)
    }

    @Test(.enabled(if: isIOS26, "AlarmKit states exist from iOS 26 (the 26.4 leg)"))
    func mapsAlarmKitStates() throws {
        guard #available(iOS 26.0, *) else { return }
        let metadata = ZTronAlarmMetadata(alarmID: "ak", title: "AK", subtitle: "sub", artworkName: "art")
        let alert = AlarmPresentation.Alert(title: "Alarm", stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
        let attributes = AlarmAttributes<ZTronAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: metadata, tintColor: .orange)
        let uuid = AlarmID("ak").alarmKitUUID
        let now = Self.now
        let counting = ActivitySnapshot(alarmAttributes: attributes, state: AlarmPresentationState(alarmID: uuid, mode: .countdown(
            .init(totalCountdownDuration: 300, previouslyElapsedDuration: 0, startDate: now, fireDate: now.addingTimeInterval(300)))), isStale: false)
        #expect(counting.alarmID == "ak" && counting.title == "AK" && counting.subtitle == "sub" && counting.artworkName == "art")
        #expect(counting.phase == .counting(start: now, fire: now.addingTimeInterval(300)) && counting.stopURL == nil)
        let paused = ActivitySnapshot(alarmAttributes: attributes, state: AlarmPresentationState(alarmID: uuid, mode: .paused(
            .init(totalCountdownDuration: 300, previouslyElapsedDuration: 210))), isStale: false)
        #expect(paused.phase == .paused(remaining: .seconds(90)))
        let before = Date()
        let alerting = ActivitySnapshot(alarmAttributes: attributes, state: AlarmPresentationState(alarmID: uuid, mode: .alert(
            .init(time: .init(hour: 7, minute: 30)))), isStale: true)
        guard case .ringing(let since) = alerting.phase else { Issue.record("alert mapped to \(alerting.phase)"); return }
        #expect(since >= before && since <= Date() && alerting.isStale)
        // Without metadata the id falls back to AlarmKit's UUID.
        let bare = ActivitySnapshot(alarmAttributes: AlarmAttributes<ZTronAlarmMetadata>(presentation: AlarmPresentation(alert: alert), tintColor: .orange),
                                    state: AlarmPresentationState(alarmID: uuid, mode: .paused(.init(totalCountdownDuration: 10, previouslyElapsedDuration: 0))), isStale: false)
        #expect(bare.alarmID == AlarmID(uuid.uuidString) && bare.title == "" && bare.artworkName == nil)
    }

    @Test func memberwiseSnapshotKeepsEveryField() {
        let snapshot = ActivitySnapshot(alarmID: "p", title: "Paused", subtitle: "", artworkName: nil,
                                        phase: .paused(remaining: .seconds(90)), isStale: false, stopURL: nil)
        #expect(snapshot.phase == .paused(remaining: .seconds(90)) && snapshot.stopURL == nil && snapshot.artwork() == nil)
    }

    @Test func stopLinksRoundTripAnyID() throws {
        for raw in ["tea", "deep link/α β", "a?b#c%", String(repeating: "x", count: 128), "🜁🜁"] {
            let id = AlarmID(raw)
            let url = try #require(StopLink.url(scheme: "demo", id: id))
            #expect(url.scheme == "demo" && url.host == "ztron-alarm")
            #expect(StopLink.alarmID(in: url, scheme: "demo") == id)
            #expect(StopLink.alarmID(in: url, scheme: "DEMO") == id)
            #expect(StopLink.alarmID(in: url, scheme: "other") == nil)
            #expect(StopLink.alarmID(in: url, scheme: nil) == nil)
            #expect(StopLink.alarmID(in: url, scheme: "") == nil)
        }
        #expect(StopLink.url(scheme: "demo", id: "tea")?.absoluteString == "demo://ztron-alarm/stop/tea")
        #expect(StopLink.url(scheme: nil, id: "tea") == nil)
        #expect(StopLink.url(scheme: "", id: "tea") == nil)
        for foreign in ["https://example.com/ztron-alarm/stop/tea", "demo://ztron-alarm/cancel/tea", "demo://ztron-alarm/stop/",
                        "demo://ztron-alarm/stop", "demo://ztron-alarm/stop/a/b", "demo://other/stop/tea", "demo:ztron-alarm"] {
            let url = try #require(URL(string: foreign))
            #expect(StopLink.alarmID(in: url, scheme: "demo") == nil, "\(foreign)")
        }
        #expect(StopLink.alarmID(in: try #require(URL(string: "Demo://ZTRON-ALARM/stop/x")), scheme: "demo") == "x")
    }
}
#endif
