import SwiftUI
import UserNotifications
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The P4 test host (SPEC §13.2, Appendix C-12): Appendix D's `activate()` in `App.init`, an on-screen log of every
/// engine event, and launch arguments the UI tests drive: `--request-authorization` (prompts once and logs the result),
/// `--schedule <seconds>` (a chime countdown with id `termination`, T-SYS-5), `--pending-count` (shows the center's
/// pending request count after every event), `--dump` (tickets, delivered and pending identifiers 1.5 s after launch),
/// `--alarmkit-probe <seconds>` (Appendix E-2: an alarm-grade countdown on rung A with a `.pcm` sine whose
/// `ztron-<digest>.caf` lands in `Library/Sounds`, forced to the A1 placement `.named("ztron-<digest>.caf")`; add
/// `--without-extension` for `.named("ztron-<digest>")`; the log shows the configuration the rung used),
/// `--silent-probe <count>` (Appendix E-1: `count` raw measurements of the Silent Mode probe, min/median/max, and the
/// precondition that blocks `probe()` here, if any), `--ui` (P7: the §9 modifiers screen, `ModifiersView`).
@main
struct TestHostApp: App {
    private let lines: AsyncStream<String>
    private let showsPending: Bool
    private let showsModifiers: Bool

    init() {
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        lines = stream
        let arguments = CommandLine.arguments
        showsPending = arguments.contains("--pending-count")
        showsModifiers = arguments.contains("--ui")
        let center = AlarmCenter.system
        // The subscription must exist before `activate()` reconciles, or a cold-start `.fired` (a notification delivered
        // while the app was dead) is emitted to nobody. The main actor is busy launching, so a main-actor task would
        // subscribe late: a detached task creates the stream (whose registration hops to the engine at once), yields, and
        // only then activates; the registration also lands during activation's first system call, before any emission.
        Task.detached(priority: .userInitiated) {
            let events = center.events
            await Task.yield()
            await Task.yield()
            center.activate()
            Task { await LaunchArguments.handle(arguments, center: center, log: continuation) }
            for await (id, event) in events {
                continuation.yield("\(id.rawValue): \(EventText.describe(event))")
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            if showsModifiers {
                ModifiersView(lines: lines)
                    .onOpenURL { _ = AlarmCenter.system.handle($0) }
            } else {
                LogView(lines: lines, showsPending: showsPending)
                    .onOpenURL { _ = AlarmCenter.system.handle($0) }
            }
        }
    }
}

enum LaunchArguments {
    static func handle(_ arguments: [String], center: AlarmCenter, log: AsyncStream<String>.Continuation) async {
        if arguments.contains("--request-authorization") {
            let authorization = await center.requestAuthorization()
            log.yield("authorization: \(authorization.notifications) alarms: \(authorization.alarms)")
        }
        if let position = arguments.firstIndex(of: "--alarmkit-probe"), position + 1 < arguments.count,
           let seconds = Double(arguments[position + 1]) {
            await alarmKitProbe(seconds: seconds, withoutExtension: arguments.contains("--without-extension"), center: center, log: log)
        }
        if let position = arguments.firstIndex(of: "--silent-probe"), position + 1 < arguments.count,
           let count = Int(arguments[position + 1]) {
            await silentProbe(count: count, log: log)
        }
        if arguments.contains("--dump") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let tickets = await center.tickets
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications().map(\.request.identifier).sorted()
            let pending = await center.pendingNotificationRequests().map(\.identifier).sorted()
            log.yield("dump: tickets \(tickets.map(\.id.rawValue)) delivered \(delivered) pending \(pending)")
        }
        if let position = arguments.firstIndex(of: "--schedule"), position + 1 < arguments.count,
           let seconds = Double(arguments[position + 1]) {
            let alarm = Alarm.countdown("termination", .seconds(seconds)).titled("T-SYS-5").subtitled("termination leg")
            await schedule(alarm, through: center, log: log)
        }
    }

    /// Appendix E-2 (SPEC §7.2): the rung's sound placement is forced to A1 through the services' `AlarmKitIDStore`
    /// (package access, Appendix C-17), a 3 s sine is prepared (its notification variant is `Library/Sounds/ztron-<digest>.caf`),
    /// the countdown is scheduled alarm-grade so the ladder takes rung A, and the configuration the rung handed to
    /// `AlarmManager.schedule` is logged. On 18.2 the ladder has no rung A and the log shows `scheduled notification`.
    private static func alarmKitProbe(seconds: Double, withoutExtension: Bool, center: AlarmCenter,
                                      log: AsyncStream<String>.Continuation) async {
        let store = SystemEngine.services.clock.alarmKitIDs
        await store.overrideSound(withoutExtension ? .librarySoundsWithoutExtension : .librarySounds)
        let track = PCMTrack.mono().appendingSine(frequency: 660, duration: .seconds(0.4))
            .appendingSilence(.seconds(0.1)).appendingSine(frequency: 880, duration: .seconds(0.4)).repeated(3)
        let alarm = Alarm.countdown("e2-probe", .seconds(seconds)).sound(.pcm(track)).ringsUntilStopped()
            .titled("E-2 probe").subtitled(withoutExtension ? "named without extension" : "named with .caf")
        await schedule(alarm, through: center, log: log)
        if let ticket = await center.ticket("e2-probe"), case .prepared(let asset) = ticket.alarm.sound {
            let sounds = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Sounds/" + (asset.notificationFileName ?? "-"))
            log.yield("probe: asset \(asset.notificationFileName ?? "-") in Library/Sounds \(sounds) rung \(ticket.delivery.rung)")
        }
        log.yield("probe: configuration \(await store.lastScheduledConfiguration ?? "none (the rung was not used)")")
    }

    /// Appendix E-1 (SPEC §7.5): `count` raw completion times of the silent system sound in milliseconds (the device
    /// protocol runs 20 muted and 20 unmuted), with the precondition that stops `probe()` on this host, if any. On the
    /// simulator the blocker is `simulator` and `probe()` is `.unknown` whatever the times say.
    private static func silentProbe(count: Int, log: AsyncStream<String>.Continuation) async {
        let probe = SystemEngine.services.probe.silentMode
        let blocker = await probe.blocker()
        var runs: [Double] = []
        for _ in 0 ..< max(count, 1) {
            if let span = await SilentModeProbe.measure() { runs.append(span.seconds * 1_000) }
        }
        let samples = runs.sorted()
        let describe = { (value: Double?) in value.map { String(format: "%.1f", $0) } ?? "-" }
        let median = samples.isEmpty ? nil : samples[samples.count / 2]
        log.yield("silent-probe: blocker \(blocker.map { "\($0)" } ?? "none") runs \(samples.count) min \(describe(samples.first)) "
            + "median \(describe(median)) max \(describe(samples.last)) ms thresholds \(describe(SilentModeProbe.onThreshold.seconds * 1_000))/"
            + "\(describe(SilentModeProbe.offThreshold.seconds * 1_000)) probe() \(await probe.probe())")
        // In run order, for T-PRF-8 (SPEC §11: the first run is the warm-up, the median of the next five is the measure).
        log.yield("silent-probe runs ms: \(runs.map { describe($0) }.joined(separator: " "))")
    }

    /// `activate()` is fire-and-forget; a schedule that arrives first is retried.
    private static func schedule(_ alarm: Alarm, through center: AlarmCenter, log: AsyncStream<String>.Continuation) async {
        for _ in 0 ..< 200 {
            do {
                let ticket = try await center.schedule(alarm)
                log.yield("ticket: \(ticket.id.rawValue) fires at \(ticket.nextFireDate.map { "\($0.timeIntervalSince1970)" } ?? "never")")
                return
            } catch AlarmError.notActivated {
                try? await Task.sleep(nanoseconds: 50_000_000)
            } catch {
                log.yield("schedule failed: \(error)")
                return
            }
        }
        log.yield("schedule failed: the engine never activated")
    }
}

enum EventText {
    static func describe(_ event: AlarmEvent) -> String {
        switch event {
        case .scheduled(let delivery): return "scheduled \(delivery.rung)"
        case .fired(let occurrence, _): return "fired \(occurrence)"
        case .ringing(let occurrence): return "ringing \(occurrence)"
        case .stopped(let source): return "stopped \(source)"
        case .cancelled: return "cancelled"
        case .completed: return "completed"
        case .degraded(let from, let to, _): return "degraded \(from) -> \(to)"
        case .liveActivity(let status): return "liveActivity \(status)"
        case .failed(let error): return "failed \(error)"
        }
    }
}
