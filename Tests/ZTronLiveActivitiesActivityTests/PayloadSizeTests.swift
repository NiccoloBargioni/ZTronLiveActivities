#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// T-ACT-2 (R-20, I-2): the attributes with every field at its cap, plus each content state, encode under 4 KB.
@Suite struct PayloadSizeTests {
    /// 32 four-byte scalars: 128 UTF-8 bytes, the `AlarmID` cap, every byte percent-encoded in the stop link (3× size).
    static let longestID = AlarmID(String(repeating: "\u{1F701}", count: 32))

    @available(iOS 16.2, *)
    @Test func maximalAttributesAndEveryPhaseStayUnder4KB() throws {
        let id = Self.longestID
        #expect(id.rawValue.utf8.count == AlarmID.maximumBytes)
        let title = String(repeating: "W", count: Alarm.titleLimit)
        let subtitle = String(repeating: "é", count: Alarm.titleLimit)
        let artwork = String(repeating: "a", count: Alarm.artworkNameLimit)
        let url = try #require(StopLink.url(scheme: "ztronliveactivitiesdemoapp", id: id))
        #expect(url.absoluteString.count > 400)
        let attributes = TimerActivityAttributes(alarmID: id, title: title, subtitle: subtitle, artworkName: artwork,
                                                 ringing: .untilStopped(timeout: .minutes(10)), schemeStopURL: url)
        let encoder = JSONEncoder()
        let attributesBytes = try encoder.encode(attributes).count
        let now = Date(timeIntervalSince1970: 1_800_000_000.123)
        let phases: [ActivityPhaseSnapshot] = [
            .counting(start: now, fire: now.addingTimeInterval(36_000)),
            .ringing(since: now),
            .finished(at: now),
            .waiting(next: now.addingTimeInterval(86_400), interval: .hours(24), occurrence: 1_000_000, total: 1_000_000),
        ]
        var total = attributesBytes
        var largest = 0
        for phase in phases {
            let bytes = try encoder.encode(TimerActivityAttributes.ContentState(phase: phase)).count
            print("T-ACT-2 content state \(phase): \(bytes) bytes")
            largest = max(largest, bytes)
            total += bytes
            #expect(attributesBytes + bytes <= 4096)
        }
        print("T-ACT-2 attributes: \(attributesBytes) bytes; largest payload (attributes + one state): \(attributesBytes + largest) bytes; attributes + every state: \(total) bytes")
        #expect(total <= 4096)

        let decoded = try JSONDecoder().decode(TimerActivityAttributes.self, from: encoder.encode(attributes))
        #expect(decoded.alarmID == id && decoded.title == title && decoded.subtitle == subtitle)
        #expect(decoded.artworkName == artwork && decoded.ringing == .untilStopped(timeout: .minutes(10)) && decoded.schemeStopURL == url)
        for phase in phases {
            let state = TimerActivityAttributes.ContentState(phase: phase)
            #expect(try JSONDecoder().decode(TimerActivityAttributes.ContentState.self, from: encoder.encode(state)) == state)
        }
    }
}
#endif
