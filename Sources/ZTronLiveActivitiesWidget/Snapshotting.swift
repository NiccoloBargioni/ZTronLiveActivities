#if os(iOS)
import ActivityKit
import AlarmKit
import WidgetKit
import ZTronLiveActivitiesActivity

// SPEC §8.1: the context-based initialisers live here, in the only module that imports WidgetKit.

@available(iOS 16.2, *)
extension ActivitySnapshot {
    public init(_ context: ActivityViewContext<TimerActivityAttributes>) {
        self.init(attributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}

@available(iOS 26.0, *)
extension ActivitySnapshot {
    public init(_ context: ActivityViewContext<AlarmAttributes<ZTronAlarmMetadata>>) {
        self.init(alarmAttributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}
#endif
