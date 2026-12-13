#if os(iOS)
import Foundation
import Testing
@testable import ZTronLiveActivities
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// Runs unhosted too: the center's artwork and deep-link plumbing over a manifest the test declares, and the presenter's
/// below-16.2 branch (§8.7, T-AVL-1 calls it again at P7). Nothing here activates an engine, so no system singleton is
/// touched outside the host.
@Suite struct CenterPlumbingTests {
    static let manifest = HostManifest(supportsLiveActivities: true, hasAlarmKitUsageDescription: false,
                                       hasFocusUsageDescription: false, hasAudioBackgroundMode: false,
                                       urlScheme: "demo", appGroup: nil)

    static func center(manifest: HostManifest) -> (AlarmCenter, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-center-\(UUID().uuidString)", isDirectory: true)
        let services = SystemServices(bundle: .main, manifest: manifest, storageURL: root)
        return (AlarmCenter(engine: Engine(services: services), services: services), root)
    }

    @Test func artworkWithoutAnAppGroupThrowsBackend() throws {
        let (center, root) = Self.center(manifest: Self.manifest)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(center.services.appGroupURL == nil)
        let error = #expect(throws: AlarmError.self) { try center.storeArtwork(try TestImage.make(width: 16, height: 16), named: "cover") }
        guard case .backend(let message)? = error else {
            Issue.record("expected .backend, got \(String(describing: error))")
            return
        }
        #expect(message.contains("App Group"))
    }

    @Test func deepLinksNeedTheHostScheme() throws {
        let (withScheme, root) = Self.center(manifest: Self.manifest)
        defer { try? FileManager.default.removeItem(at: root) }
        for foreign in ["https://example.com/ztron-alarm/stop/x", "demo://other/stop/x", "demo://ztron-alarm/cancel/x",
                        "demo://ztron-alarm/stop/", "ztrontesthost://ztron-alarm/stop/x"] {
            #expect(withScheme.handle(try #require(URL(string: foreign))) == false, "\(foreign)")
        }
        let (noScheme, root2) = Self.center(manifest: .empty)
        defer { try? FileManager.default.removeItem(at: root2) }
        #expect(noScheme.handle(try #require(URL(string: "demo://ztron-alarm/stop/x"))) == false)
        #expect(noScheme.handle(URL(fileURLWithPath: "/ztron-alarm/stop/x")) == false)
    }

    @Test func presenterReportsUnavailableBelow16_2AndWithoutTheKey() async throws {
        let fallback = ActivityKitPresenter(manifest: Self.manifest, available: false)
        #expect(await fallback.enabled() == .unavailable)
        let now = Date()
        let delivery = Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false,
                                breaksThroughFocus: false, customSoundInBackground: false, timeoutEnforced: true,
                                precision: .seconds(1), burstCount: 0, materializedOccurrences: 0)
        let scheduled = ScheduledAlarm(alarm: .countdown("fallback", .minutes(1)), asset: .system, scheduledAt: now,
                                       delivery: delivery, occurrences: [], liveActivityID: nil, alarmKitID: nil,
                                       keepAlive: false, criticalAlerts: false)
        let error = await #expect(throws: AlarmError.self) {
            try await fallback.request(scheduled, phase: .counting(start: now, fire: now.addingTimeInterval(60)), staleDate: nil)
        }
        guard case .backend? = error else {
            Issue.record("expected .backend, got \(String(describing: error))")
            return
        }
        await fallback.update("x", phase: .ringing(since: now), staleDate: nil)
        await fallback.end("x", phase: .finished(at: now), dismissAfter: now)
        await fallback.end("x", phase: nil, dismissAfter: nil)
        #expect(await fallback.activeIDs() == [])

        let unsupported = ActivityKitPresenter(manifest: .empty)
        #expect(unsupported.available == ActivityKitPresenter.platformHasActivities)
        #expect(await unsupported.enabled() == .unavailable)
        if #available(iOS 16.2, *) { #expect(ActivityKitPresenter.platformHasActivities) }
    }

    @Test func servicesTakeTheManifestOverTheBundle() {
        let services = SystemServices(bundle: .main, manifest: Self.manifest, storageURL: FileManager.default.temporaryDirectory)
        #expect(services.manifest == Self.manifest && services.activities.manifest == Self.manifest)
        #expect(services.appGroupURL == nil)
    }
}
#endif
