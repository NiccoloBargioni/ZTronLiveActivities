import Foundation

/// `AsyncStream` fan-out (SPEC §6.1): one continuation per subscriber, `.bufferingNewest(64)`, per-alarm streams
/// finished after `.cancelled` or `.completed`. Lives inside the engine actor; tokens let `onTermination` unsubscribe.
package struct EventBus: Sendable {
    package typealias Pair = (id: AlarmID, event: AlarmEvent)

    /// Events kept per subscriber between reads.
    package static let buffer = 64

    private var perAlarm: [AlarmID: [UUID: AsyncStream<AlarmEvent>.Continuation]] = [:]
    private var global: [UUID: AsyncStream<Pair>.Continuation] = [:]
    private var audibility: [UUID: AsyncStream<Audibility>.Continuation] = [:]

    package init() {}

    /// How many subscribers listen to `id`.
    package func subscribers(of id: AlarmID) -> Int { perAlarm[id]?.count ?? 0 }
    package var globalSubscribers: Int { global.count }
    package var audibilitySubscribers: Int { audibility.count }

    package mutating func subscribe(to id: AlarmID) -> (token: UUID, stream: AsyncStream<AlarmEvent>) {
        let (stream, continuation) = AsyncStream.makeStream(of: AlarmEvent.self, bufferingPolicy: .bufferingNewest(Self.buffer))
        let token = UUID()
        perAlarm[id, default: [:]][token] = continuation
        return (token, stream)
    }

    package mutating func subscribeGlobal() -> (token: UUID, stream: AsyncStream<Pair>) {
        let (stream, continuation) = AsyncStream.makeStream(of: Pair.self, bufferingPolicy: .bufferingNewest(Self.buffer))
        let token = UUID()
        global[token] = continuation
        return (token, stream)
    }

    package mutating func subscribeAudibility() -> (token: UUID, stream: AsyncStream<Audibility>) {
        let (stream, continuation) = AsyncStream.makeStream(of: Audibility.self, bufferingPolicy: .bufferingNewest(Self.buffer))
        let token = UUID()
        audibility[token] = continuation
        return (token, stream)
    }

    package mutating func unsubscribe(_ token: UUID, from id: AlarmID) {
        perAlarm[id]?[token] = nil
        if perAlarm[id]?.isEmpty == true { perAlarm[id] = nil }
    }

    package mutating func unsubscribeGlobal(_ token: UUID) { global[token] = nil }

    package mutating func unsubscribeAudibility(_ token: UUID) { audibility[token] = nil }

    /// Delivers `event` to the alarm's subscribers and to every global subscriber.
    package func emit(_ event: AlarmEvent, for id: AlarmID) {
        for continuation in perAlarm[id, default: [:]].values { continuation.yield(event) }
        for continuation in global.values { continuation.yield((id: id, event: event)) }
    }

    package func emit(_ value: Audibility) {
        for continuation in audibility.values { continuation.yield(value) }
    }

    /// Finishes the per-alarm streams of `id` (after `.cancelled` / `.completed`).
    package mutating func finish(_ id: AlarmID) {
        for continuation in perAlarm[id, default: [:]].values { continuation.finish() }
        perAlarm[id] = nil
    }

    /// Finishes every stream (engine shutdown).
    package mutating func finishAll() {
        for streams in perAlarm.values { for continuation in streams.values { continuation.finish() } }
        for continuation in global.values { continuation.finish() }
        for continuation in audibility.values { continuation.finish() }
        perAlarm = [:]
        global = [:]
        audibility = [:]
    }
}
