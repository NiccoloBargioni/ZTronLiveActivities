#if os(iOS)
import AppIntents
import Foundation
import ZTronLiveActivitiesCore

/// The Stop button of the Live Activity and the AlarmKit `stopIntent` (SPEC §8.5). Runs in the app process (F-7) and
/// reaches the engine through `IntentMailbox`, because this module cannot depend on the app module (§3.1).
@available(iOS 17.0, *)
public struct StopAlarmIntent: LiveActivityIntent {
    /// The name the system shows for the intent.
    public static let title: LocalizedStringResource = "Stop Alarm"
    /// `false`: Shortcuts and Spotlight do not offer the intent; it runs only from the Live Activity's Stop button and
    /// as AlarmKit's `stopIntent` (§8.5).
    public static let isDiscoverable = false

    /// The `AlarmID.rawValue` of the alarm to stop.
    @Parameter(title: "Alarm")
    public var alarmID: String

    /// The empty intent `AppIntent` requires, `alarmID` unset; the package's Stop button and AlarmKit `stopIntent`
    /// carry the alarm's id (§8.5).
    public init() {}

    package init(alarmID: AlarmID) {
        self.alarmID = alarmID.rawValue
    }

    /// Posts `stopRequest`, waits for the engine's `stopHandled` with the same id for at most `IntentMailbox.timeout`
    /// (§8.5: the timeout only means the host forgot `activate()`), and returns `.result()` either way. The observer is
    /// installed before the request is posted, so the answer cannot be missed. The timeout races the observation against
    /// `ContinuousClock.sleep`, the one sleep outside `Probes/SystemTimeSource.swift` (Appendix C-14).
    public func perform() async throws -> some IntentResult {
        let id = alarmID
        let center = NotificationCenter.default
        let answers = AsyncStream<Void> { continuation in
            // The opaque observer token only travels to `removeObserver`; Foundation does not mark it Sendable.
            nonisolated(unsafe) let token = center.addObserver(forName: IntentMailbox.stopHandled, object: nil, queue: nil) { note in
                if note.userInfo?[IntentMailbox.idKey] as? String == id { continuation.yield(()) }
            }
            continuation.onTermination = { _ in center.removeObserver(token) }
        }
        center.post(name: IntentMailbox.stopRequest, object: nil, userInfo: [IntentMailbox.idKey: id])
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in answers { return }
            }
            group.addTask {
                try? await ContinuousClock().sleep(for: .seconds(IntentMailbox.timeout.seconds))
            }
            await group.next()
            group.cancelAll()
        }
        return .result()
    }
}
#endif
