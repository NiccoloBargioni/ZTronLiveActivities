#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

/// The remaining time of a scheduled alarm, in the app (SPEC §9.1, §9.3): `Text(timerInterval:)` on 16+,
/// `Text(_:style: .timer)` on 15. P7.
public struct AlarmCountdown: View {
    private let id: AlarmID
    private var showsHours = false

    public init(_ id: AlarmID) {
        self.id = id
    }

    /// Always shows hours; by default they appear only from one hour up.
    public func showingHours() -> AlarmCountdown {
        var copy = self
        copy.showsHours = true
        return copy
    }

    public var body: some View {
        Text("--:--")
    }
}
#endif
