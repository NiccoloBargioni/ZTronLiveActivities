import SwiftUI
import UserNotifications
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The P4 test host (SPEC §13.2, Appendix C-12): Appendix D's `activate()` in `App.init`, an on-screen log of every
/// engine event, and launch arguments the UI tests drive: `--request-authorization` (prompts once and logs the result),
/// `--schedule <seconds>` (a chime countdown with id `termination`, T-SYS-5), `--pending-count` (shows the center's
/// pending request count after every event), `--dump` (tickets, delivered and pending identifiers 1.5 s after launch).
@main
struct TestHostApp: App {
    private let lines: AsyncStream<String>
    private let showsPending: Bool

    init() {
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        lines = stream
        let arguments = CommandLine.arguments
        showsPending = arguments.contains("--pending-count")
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
            LogView(lines: lines, showsPending: showsPending)
                .onOpenURL { _ = AlarmCenter.system.handle($0) }
        }
    }
}

enum LaunchArguments {
    static func handle(_ arguments: [String], center: AlarmCenter, log: AsyncStream<String>.Continuation) async {
        if arguments.contains("--request-authorization") {
            let authorization = await center.requestAuthorization()
            log.yield("authorization: \(authorization.notifications)")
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
