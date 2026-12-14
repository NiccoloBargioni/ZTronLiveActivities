#if os(iOS)
import ActivityKit
import AlarmKit
import WidgetKit
import ZTronLiveActivitiesActivity

// SPEC §8.1: the context-based initialisers live here, in the only module that imports WidgetKit.

@available(iOS 16.2, *)
extension ActivitySnapshot {
    /// The snapshot of the package's own activity in a widget view: `init(attributes:state:isStale:)` with the
    /// context's attributes, state and `isStale` (§8.1).
    public init(_ context: ActivityViewContext<TimerActivityAttributes>) {
        self.init(attributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}

@available(iOS 26.0, *)
extension ActivitySnapshot {
    /// The snapshot of an AlarmKit activity in a widget view: `init(alarmAttributes:state:isStale:)` with the
    /// context's attributes, state and `isStale` (§8.1).
    public init(_ context: ActivityViewContext<AlarmAttributes<ZTronAlarmMetadata>>) {
        self.init(alarmAttributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}
#endif
