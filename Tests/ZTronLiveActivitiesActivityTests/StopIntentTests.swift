#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// T-ACT-4 (R-02): `StopAlarmIntent.perform()` returns as soon as the engine answers `stopHandled` with the same id, and
/// after about 2 s (`IntentMailbox.timeout`) when nobody answers or only another alarm is answered.
@Suite(.serialized) struct StopIntentTests {
    /// A stand-in engine: answers every `stopRequest` with `stopHandled` carrying `answerID ?? the requested id`.
    private static func answering(with answerID: String? = nil) -> NSObjectProtocol {
        let center = NotificationCenter.default
        return center.addObserver(forName: IntentMailbox.stopRequest, object: nil, queue: nil) { note in
            guard let raw = note.userInfo?[IntentMailbox.idKey] as? String else { return }
            center.post(name: IntentMailbox.stopHandled, object: nil, userInfo: [IntentMailbox.idKey: answerID ?? raw])
        }
    }

    @available(iOS 17.0, *)
    @Test func returnsAtOnceWhenTheEngineAnswers() async throws {
        let token = Self.answering()
        defer { NotificationCenter.default.removeObserver(token) }
        let started = Date()
        _ = try await StopAlarmIntent(alarmID: AlarmID("intent-\(UUID().uuidString)")).perform()
        #expect(Date().timeIntervalSince(started) < 1)
    }

    @available(iOS 17.0, *)
    @Test func timesOutAfterTwoSecondsWithoutAnAnswer() async throws {
        let started = Date()
        _ = try await StopAlarmIntent(alarmID: "nobody-home").perform()
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed >= 1.8 && elapsed <= 4, "elapsed \(elapsed) s")
    }

    @available(iOS 17.0, *)
    @Test func ignoresAnswersForOtherAlarms() async throws {
        let token = Self.answering(with: "someone-else")
        defer { NotificationCenter.default.removeObserver(token) }
        let started = Date()
        _ = try await StopAlarmIntent(alarmID: "mine").perform()
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed >= 1.8 && elapsed <= 4, "elapsed \(elapsed) s")
    }

    @available(iOS 17.0, *)
    @Test func carriesTheAlarmIDAndStaysHidden() {
        let intent = StopAlarmIntent()
        intent.alarmID = "x"
        #expect(intent.alarmID == "x")
        #expect(StopAlarmIntent(alarmID: "pasta").alarmID == "pasta")
        #expect(StopAlarmIntent.isDiscoverable == false && StopAlarmIntent.openAppWhenRun == false)
        #expect(IntentMailbox.timeout == .seconds(2))
    }
}
#endif
