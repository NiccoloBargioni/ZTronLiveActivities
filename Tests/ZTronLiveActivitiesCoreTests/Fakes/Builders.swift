import Foundation
@testable import ZTronLiveActivitiesCore

/// Registry records for the pure engine tests.
enum Build {
    static func scheduled(_ alarm: Alarm, rung: DeliveryRung = .notification, at scheduledAt: Date = Harness.t0,
                          asset: SoundAsset = .system, authorization: Authorization = .notificationsOnly,
                          occurrences: [Occurrence]? = nil, liveActivityID: String? = nil, keepAlive: Bool = false,
                          critical: Bool = false, calendar: Calendar = Fixtures.rome) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: scheduledAt,
                       delivery: Ladder.delivery(rung: rung, authorization: authorization, asset: asset, burstCount: 0, materialized: 0),
                       occurrences: occurrences ?? Materializer.initialOccurrences(for: alarm.schedule, scheduledAt: scheduledAt, calendar: calendar),
                       liveActivityID: liveActivityID, alarmKitID: rung == .alarmKit ? alarm.id.alarmKitUUID : nil,
                       keepAlive: keepAlive, criticalAlerts: critical)
    }

    static func occurrence(_ date: Date, _ index: Int, _ identifiers: [String] = [], fired: Bool = false) -> Occurrence {
        Occurrence(date: date, index: index, requestIdentifiers: identifiers, fired: fired)
    }

    /// A prepared asset that names files (no file exists; the pure tests never open them).
    static let asset = SoundAsset(digest: "0123456789abcdef", notificationFileName: "ztron-0123456789abcdef.caf",
                                  playbackURL: URL(fileURLWithPath: "/container/pcm.caf"), duration: .seconds(45),
                                  notificationDuration: .seconds(29.5), bundledFileName: nil)
    static let bundledAsset = SoundAsset(digest: "fedcba9876543210", notificationFileName: "ztron-fedcba9876543210.caf",
                                         playbackURL: URL(fileURLWithPath: "/bundle/ding.caf"), duration: .seconds(3),
                                         notificationDuration: .seconds(3), bundledFileName: "ding.caf")
}

/// A temporary directory removed afterwards.
func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-registry-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: url.appendingPathComponent("Library/Application Support/ZTronLiveActivities").path)
        try? FileManager.default.removeItem(at: url)
    }
    try body(url)
}
