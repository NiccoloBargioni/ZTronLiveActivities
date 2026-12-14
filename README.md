# ZTronLiveActivities

Timers, clock alarms and periodic alarms for **iOS 15+** that play a track at expiry (mp3, m4a, wav, aiff, caf, or PCM
rendered in code), show a Live Activity on the Lock Screen and in the Dynamic Island (16.2+), survive background and
termination, break through Silent Mode and Focus on every rung where the platform allows it (and otherwise detect both
and report them), and cancel at once (system removal ≤ 50 ms, silence ≤ 20 ms). Swift 6 (tools 6.0, strict
concurrency), Xcode 26+, zero dependencies; no UIKit, Combine, `AnyView`, `ObservableObject` or type erasure. Four
products, no umbrella re-export: `ZTronLiveActivitiesCore` (the `Alarm` chain, schedule maths, sound pipeline, slot
budget; host-testable), `ZTronLiveActivities` (`AlarmCenter`, the delivery rungs, SwiftUI modifiers),
`ZTronLiveActivitiesActivity` (activity attributes, `ActivitySnapshot`, `StopAlarmIntent`, `ZTronLiveActivitiesIntents`)
and `ZTronLiveActivitiesWidget` (`ActivityPresentation`, `CountdownPresentation`, the two Live Activity widgets). The
app target imports `ZTronLiveActivitiesCore` and `ZTronLiveActivities` (plus `ZTronLiveActivitiesActivity` for its App
Intents package); the widget extension imports `ZTronLiveActivitiesWidget` (plus `ZTronLiveActivitiesActivity` when a
custom presentation names `ActivitySnapshot`). The specification is [`SPEC.md`](SPEC.md).

## Interface

**Alarms** (`import ZTronLiveActivitiesCore`): a value built by chaining. Every verb returns a copy; a verb that does
not apply to the schedule kind is a documented no-op.

```swift
let pasta = Alarm.countdown("pasta", .minutes(10))         // a timer; Alarm.countdown(.minutes(10)) takes a unique id
    .titled("Pasta").subtitled("Spaghetti")                // ≤ 120 characters each
    .sound(.bundled("ding.caf"))                           // or .system (default), .file(url), .pcm(track)
    .ringsUntilStopped(timeout: .minutes(2))               // alarm-grade, 10 s…10 min; .ringsOnce() = chime (default)
    .liveActivity().artwork("pasta")                       // Lock Screen + Dynamic Island; .noLiveActivity() undoes it
let call = Alarm.at("call", Date(timeIntervalSinceNow: 3_600)).ringsOnce()   // a fixed date (past → .pastDate)
let wake = Alarm.at("wake", hour: 7, minute: 30)           // the next 07:30; without .weekly it fires once
    .weekly(.monday, .wednesday, .friday).ringsUntilStopped()
let beep = PCMTrack.mono().appendingSine(frequency: 880, duration: .seconds(0.2)).appendingSilence(.seconds(0.1))
let hiit = Alarm.every("hiit", .seconds(45)).sound(.pcm(beep.repeated(3)))   // fires at start + k·45 s, k ≥ 1
    .starting(at: Date(timeIntervalSinceNow: 10)).occurrences(8)            // or .ending(at:); unbounded by default
```

**`AlarmCenter`** (`import ZTronLiveActivities`): one engine per process; mode copies share it.

```swift
import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

@main struct HostApp: App {
    init() { AlarmCenter.system.activate() }       // idempotent, never prompts; here so cold starts reach it
    var body: some Scene {                         // onOpenURL: the 16.x Stop link <scheme>://ztron-alarm/stop/<id>
        WindowGroup { ContentView().onOpenURL { _ = AlarmCenter.system.handle($0) } }
    }
}

func cook(artwork: CGImage) async throws {
    let center = AlarmCenter.system                // or a mode copy, below
    let auth = await center.requestAuthorization() // the only call that prompts; `await center.authorization` does not
    try center.storeArtwork(artwork, named: "pasta")   // App Group Artwork/pasta.png, ≤ 512 px
    let ticket = try await center.schedule(pasta)  // AlarmTicket; the same id again replaces; throws AlarmError
    print(auth.bestRung, ticket.delivery.rung, ticket.nextFireDate ?? .distantFuture, await center.tickets.count)
    Task { for await event in center.events(of: "pasta") { print(event) } }    // ends after .cancelled/.completed
    Task { for await (id, event) in center.events { print(id, event) } }       // every alarm
    // audibility: on change, after each schedule, and on probeAudibility()
    Task { for await audibility in center.audibility { print(audibility) } }
    center.stop("pasta")                           // silence now; periodic/weekly alarms keep later occurrences
    center.cancel("pasta"); center.cancelAll()     // stop + drop every occurrence; non-async, idempotent, never throw
}
// A host that owns UNUserNotificationCenter.delegate activates AlarmCenter.system.forwardingNotifications(), then:
//   willPresent → center.presentationOptions(for: notification) ?? its own   (nil: not ours; ours: [.banner, .list])
//   didReceive  → if !center.handle(response) { its own }                     (true: ours)
```

Modes chain: `keepingAliveInBackground()` (see App Review risks) and `withCriticalAlerts()` (the host holds Apple's
Critical Alerts entitlement: `requestAuthorization()` asks for it and rung C becomes eligible; outside this mode
`criticalAlerts` reads `.unavailable`) stamp the alarms scheduled through the copy; `forwardingNotifications()` (above)
changes `activate()`. `ticket(_:)` / `tickets` read the registry; `reconcile()`
is for hosts without the SwiftUI modifiers. Events: `.scheduled(Delivery)`, `.fired(occurrence:at:)` (exactly once per
occurrence), `.ringing(occurrence:)`, `.stopped(StopSource)`, `.cancelled`, `.completed`, `.degraded(from:to:reason:)`,
`.liveActivity(LiveActivityStatus)`, `.failed(AlarmError)`. `Audibility.silentMode` comes from timing a silent system
sound (≤ 100 ms ⇒ `.on`, ≥ 350 ms ⇒ `.off`; frozen defaults pending the device measurement, Appendix C-23) and is
`.unknown` on the simulator, while the ringer is busy or between the thresholds: an answer to handle, not an error.
`focus` is `.notAuthorized` without the Communication Notifications capability, `NSFocusStatusUsageDescription` and the
user's consent.

**SwiftUI** (`import ZTronLiveActivities`):

```swift
struct ContentView: View {
    @State private var cooking = false
    @State private var muted = false
    var body: some View {
        VStack { Toggle("Pasta", isOn: $cooking); AlarmCountdown("pasta").showingHours() }   // also "Ringing", "Done"
            .alarm(pasta, isActive: $cooking)                       // on: schedule · off: cancel · new value: replace
            .onAlarmEvent("pasta") { event in print(event) }        // on the main actor
            .onAlarmEvents { id, event in print(id, event) }        // every alarm
            .onAudibilityChange { muted = $0.silentMode == .on }    // on appear and on every change
            .alarmCenter(AlarmCenter.system.keepingAliveInBackground())   // for the modifiers above; default .system
    }
}
```

The binding follows the registry: set on appear, cleared by `.cancelled`/`.completed` and by a failed schedule (which
also emits `.failed`); a disappearing view never cancels. The modifiers reconcile and probe once per scene activation,
combined into one run (Appendix C-21). `AlarmCountdown` draws `Text(timerInterval:)` on 16+ and `Text(_:style:
.timer)` on 15; nothing polls.

**Live Activity widgets** (widget extension, deployment target ≥ 16.2):

```swift
import SwiftUI
import WidgetKit
import ZTronLiveActivitiesActivity   // ActivitySnapshot, for a custom presentation
import ZTronLiveActivitiesWidget

@main struct HostWidgets: WidgetBundle {
    var body: some Widget {
        ZTronTimerActivity(CountdownPresentation())                                  // the package's activities
        if #available(iOS 26, *) { ZTronAlarmKitActivity(CountdownPresentation()) }  // rung A, driven by the system
    }
}

struct MinimalPresentation: ActivityPresentation {  // eight typed regions, no AnyView; init() required (implicit here)
    var keylineTint: Color? { .mint }                // optional: defaults to nil
    func lockScreen(_ s: ActivitySnapshot) -> some View {
        HStack {
            if let art = s.artwork() {                                       // App Group artwork; nil without one
                Image(art, scale: 1, label: Text(s.title)).resizable().frame(width: 40, height: 40)
            }
            Text(s.title).bold(); Spacer(); remaining(s)
            if let stop = s.stopURL { Link("Stop", destination: stop) }      // set when the host declares a scheme
        }.padding()
    }
    func expandedLeading(_ s: ActivitySnapshot) -> some View { Image(systemName: "timer") }
    func expandedTrailing(_ s: ActivitySnapshot) -> some View { remaining(s) }
    func expandedCenter(_ s: ActivitySnapshot) -> some View { Text(s.title) }
    func expandedBottom(_ s: ActivitySnapshot) -> some View { EmptyView() }  // EmptyView: region absent
    func compactLeading(_ s: ActivitySnapshot) -> some View { Image(systemName: "timer") }
    func compactTrailing(_ s: ActivitySnapshot) -> some View { remaining(s) }
    func minimal(_ s: ActivitySnapshot) -> some View { Image(systemName: "timer") }
    @ViewBuilder private func remaining(_ s: ActivitySnapshot) -> some View {
        switch s.phase {
        case .counting(let start, let fire) where !s.isStale: Text(timerInterval: start...fire, countsDown: true)
        case .waiting(let next, _, _, _): Text(next, style: .timer)          // periodic: to the next occurrence
        case .counting, .ringing: Text("Time's up")                          // a stale countdown has fired
        case .paused(let left): Text("Paused, \(Int(left.seconds)) s")       // an AlarmKit countdown the user paused
        case .finished: Text("Done")
        }
    }
}
```

Either widget takes any presentation: `ZTronTimerActivity(MinimalPresentation())`, or
`ZTronTimerActivity<MinimalPresentation>()`, which is why `init()` is a requirement (Appendix C-2).
`CountdownPresentation` (artwork, title, countdown, progress, Stop) takes `.accented(_:)` (default orange),
`.hidingArtwork()`, `.hidingSubtitle()`; its Stop is `Button(intent:)` on 17+, a `Link` to the scheme on 16.2–16.x,
nothing without a scheme. Without a Dynamic Island only the lock-screen view shows.

## Delivery ladder

`schedule` takes the highest eligible rung (D-1); `ticket.delivery` (also in `.scheduled(Delivery)`) states what holds
**with the app dead**:

| Rung (`DeliveryRung`) | Eligible when (D-1, D-2) | Survives termination | Breaks Silent Mode | Breaks Focus | Custom sound in background (§4.4) | Timeout enforced | Precision |
|---|---|---|---|---|---|---|---|
| **A** AlarmKit, iOS 26+ (`.alarmKit`) | alarm-grade, not periodic; `alarms == .authorized` (needs `NSAlarmKitUsageDescription`) | yes | yes | yes | A2: a `.bundled` caf/wav/aiff by name; else the system sound. A1 (the `Library/Sounds` copy) is pending the device check (C-19) | no (rings until dismissed) | 1 s |
| **B** private clock, iOS ≤ 16.4 (`.privateClock`) | alarm-grade, not periodic; a countdown or fixed fire within 24 h (later ones degrade to C/D/E, C-26); `ZTRON_PRIVATE_ALARMS=1` build and the in-process probe passed | yes | yes | yes | no (system tone) | no | 1 min (the fire is rounded to a whole minute, C-26) |
| **C** critical notification (`.criticalNotification`) | `withCriticalAlerts()` and `notifications`, `criticalAlerts` both `.authorized` | yes | yes | yes | yes (first 29.5 s, volume 1.0) | yes | 1 s |
| **D** time-sensitive notification (`.notification`) | `notifications` `.authorized` or `.provisional` | yes | **no** | only with the Time Sensitive capability (`timeSensitive == .authorized`) | yes (first 29.5 s) | yes | 1 s |
| **E** in-process (`.inProcessOnly`) | always; the only rung when nothing above is eligible | **no** | no (yes while alive) | no (yes while alive) | no (`false`; alive: the full track) | yes | 1 s |

- **E on top** (§4.5, §6.4): whenever the app is alive at fire time, rung E is layered on top of A–D (on A only when
  the engine's own wake comes before AlarmKit's alert, Appendix C-18) and plays the full track, looped when
  alarm-grade; in the foreground our banner comes without its own sound; background-alive, E stays quiet for chimes
  (one sound).
- **Chime-grade one-shots skip A and B** (D-2): AlarmKit and Clock alarms demand dismissal, so they take C, D or E.
- **Periodic alarms never use A or B** (D-6): bounded or `every < 60 s` → one-shot requests on C/D, topped up at every
  in-process fire and reconciliation (with the app dead the chain ends after the materialised span); unbounded with
  `every ≥ 60 s` → one repeating trigger, added at scheduling when the alarm has no `starting(at:)`; with a start date
  it runs as one-shots (ending, with the app dead, after the materialised span) until the app is alive at an on-time
  occurrence, which adds the trigger. In the background they ring chime-grade.
- **Never prompts** (D-4): `schedule` asks for nothing and `.notDetermined` counts as not eligible; call
  `requestAuthorization()` first (its `bestRung` is the rung an alarm-grade one-shot would get now; rung B shows in
  tickets only).
- **Degradation is an event** (D-5): a revoked permission moves the alarm to the next eligible notification or
  in-process rung at the next reconciliation; a rung that fails while `schedule` places it (AlarmKit's
  `maximumLimitReached` included) hands the alarm to the next rung at once; both emit `.degraded(from:to:reason:)`.
  `.alarmLimitReached` never reaches the caller (the fallback ends on E, which cannot fail, or in
  `.budgetExhausted`), and Live Activities never change the rung (D-9, Appendix C-30).
- **56-slot budget** (D-7): the package holds at most 56 of the system's 64 pending notification requests (8 left to
  the host): a burst of `min(⌈timeout ÷ notification sound length⌉, 8)` per alarm-grade one-shot, 1 per chime, one per
  weekday of a weekly alarm, ≤ 24 look-ahead per periodic alarm; soonest first, bursts shrink first; an alarm that
  cannot get one slot throws `.budgetExhausted(remaining:)`. A, B and E use none; `Delivery.burstCount` and
  `materializedOccurrences` report the share.
- **Live Activity** (D-9): independent of the rung; requested for `.liveActivity()` alarms on 16.2+ with Live
  Activities enabled, **while the app is in the foreground** and **≤ 8 h before the fire**; otherwise
  `.liveActivity(.deferred(reason:))` until a reconciliation meets the conditions; below 16.2 or without
  `NSSupportsLiveActivities` the event is `.liveActivity(.unavailable(reason:))` and no activity is ever requested. On
  rung A the system shows `ZTronAlarmKitActivity` for every countdown (`noLiveActivity()` has no effect) and the
  package requests none.

## Host integration checklist

SPEC Appendix D; `Examples/DemoApp` follows it step by step.

1. **App target:** `import ZTronLiveActivitiesCore`, `import ZTronLiveActivities`. In `App.init()`:
   `AlarmCenter.system.activate()`. Somewhere user-driven: `await AlarmCenter.system.requestAuthorization()`. Add
   `.onOpenURL { _ = AlarmCenter.system.handle($0) }` to the root scene when a URL scheme is declared.
2. **Info.plist (app):** `NSSupportsLiveActivities = YES`; `NSAlarmKitUsageDescription` (rung A);
   `NSFocusStatusUsageDescription` (Focus probe, with the Communication Notifications capability);
   `ZTronLiveActivitiesAppGroup = group.<bundle>` (optional, artwork only); `ZTronLiveActivitiesURLScheme = <scheme>`
   plus the matching `CFBundleURLTypes` entry (16.x Stop link); `UIBackgroundModes = [audio]` only with
   `keepingAliveInBackground()`.
3. **Capabilities (app):** Time Sensitive Notifications (rung D breaks Focus); Communication Notifications (Focus
   probe); App Groups (if used); Critical Alerts entitlement only if Apple granted it (rung C) — then use
   `AlarmCenter.system.withCriticalAlerts()` everywhere the center is obtained.
4. **Widget Extension target** (deployment ≥ 16.2): `import ZTronLiveActivitiesWidget`; `@main struct HostWidgets:
   WidgetBundle { var body: some Widget { ZTronTimerActivity(CountdownPresentation()); if #available(iOS 26, *) {
   ZTronAlarmKitActivity(CountdownPresentation()) } } }`; same `ZTronLiveActivitiesAppGroup` key and App Group
   capability as the app when artwork is used. The extension finds the group only through its **own** Info.plist, so
   the key is repeated there (Appendix C-15).
5. **App Intents:** in the app target, `struct HostIntents: AppIntentsPackage { static var includedPackages: [any
   AppIntentsPackage.Type] { [ZTronLiveActivitiesIntents.self] } }` (Apple's required declaration; the existential is
   Apple's), with `import AppIntents`, `import ZTronLiveActivitiesActivity` and, below a 17.0 deployment target,
   `@available(iOS 17.0, *)`.
6. **Sounds:** bundled sounds are plain resources of the app target; for rung A2 keep a `.caf`/`.wav`/`.aiff` copy
   ≤ 30 s in the bundle.
7. **Private rung (sideloaded builds only):** build with `ZTRON_PRIVATE_ALARMS=1`, sign with the entitlement the probe
   reports as required (`Documentation/probes.md`), never submit such a build to the App Store.

## App Review risks

- **Keep-alive** (`keepingAliveInBackground()`, off by default, §6.4): when the scene leaves `.active` and an alarm
  scheduled through that copy fires within 2 h, the ringer plays a silent loop (volume 0, mixed with others) until the
  fire, a cancel or the next activation, so rung E is likelier to be alive at fire time. It needs
  `UIBackgroundModes: audio` (else it is a silent no-op), never changes a `Delivery` guarantee and does not survive
  termination. Silence kept playing under the audio background mode is an App Review rejection risk (Guideline 2.5.4):
  enable it knowingly.
- **Private clock rung B** (§7.6): compiled only when the package is built with `ZTRON_PRIVATE_ALARMS=1`. It reaches
  the Clock's private `MobileTimer.framework` purely by dynamic lookup (`dlopen`, `NSClassFromString`,
  `NSSelectorFromString`; no link-time symbol), is eligible only on iOS ≤ 16.4 after its in-process probe succeeds,
  and the probe is expected to fail without Apple's private entitlement: **sideload only, never submit such a build**.
  Default builds contain no private API text: `scripts/binary-strings.sh` fails if `MobileTimer`, `MTAlarm` or
  `mobiletimerd` occur in the default binaries and asserts the flagged ones carry at least one (the framework path,
  Appendix C-28; T-PRV-1). No ≤ 16.4 device was available, so the rung is recorded `unavailable (no device)` (Appendix
  C-28). Xcode keys its package cache on the manifest's content, not the environment, so give each mode its own
  `-derivedDataPath` (Appendix C-27).

## Development

```bash
swift test --filter ZTronLiveActivitiesCoreTests   # the cheap loop: Core on the host, in seconds
swift test --enable-code-coverage -j 3 && scripts/coverage-gate.sh ZTronLiveActivitiesCore 100 100
scripts/bans.sh                                    # SPEC §2.1 bans over Sources/, Tests/, Examples/
scripts/api-surface.sh                             # public API vs the frozen Documentation/API/*.txt
scripts/binary-strings.sh                          # no private API text by default; present with the flag
xcodegen generate --spec TestHost/project.yml      # simulator test host: rungs C/D/E, A on 26.4, UI tests
xcodebuild test -project TestHost/ZTronTestHost.xcodeproj -scheme ZTronTestHost -parallel-testing-enabled NO -jobs 3 \
  -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.2'
xcodebuild test -scheme ZTronLiveActivities-Package -destination 'platform=iOS Simulator,name=iPhone 16'
```

Simulator legs: iPhone 16 and iPhone SE (3rd generation) on 18.2 (with and without a Dynamic Island), iPhone 17 on 26.4
(AlarmKit); `-j 3` at most. Device probes (Silent Mode thresholds, AlarmKit A1, the private rung) are manual:
`Documentation/probes.md`. `Examples/DemoApp` (`xcodegen generate --spec Examples/DemoApp/project.yml`) is a timer, a
clock alarm and an interval trainer with a widget extension using `CountdownPresentation` and `MinimalPresentation`,
and shows steps 1–6 of the checklist (step 7, the private rung, does not apply).
