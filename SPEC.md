# ZTronLiveActivities — Formal Specification (`SPEC.md`)

**Status:** v1.0, frozen for build · **Date:** 2026-12-07 · **Placement:** repo root of `~/Documents/ZTronLiveActivities`.
**Consumer:** the author and a Claude Code build run. This file is the **single source of truth**; deviations forced by the toolchain or by a platform probe are recorded in Appendix C, never edited into §2–§12.
**Do NOT** fetch the web during the build: every platform fact the design relies on is recorded in §2.3 with its source. Facts marked ◊ were not re-verified against the SDK; the gate that depends on one confirms it on a simulator or device and records the outcome in Appendix C.

---

## 0. Mission

A dependency-free Swift package that lets an iOS app (1) schedule **timers** (countdowns), **clock alarms** (wall-clock, optionally weekly) and **periodic alarms** (a track repeated at a regular interval) through one chain of calls or through SwiftUI view modifiers; (2) **plays an audio track at expiry** from `.mp3`, `.wav`, `.caf`, `.aiff`, `.m4a` or from PCM rendered in code; (3) shows a **Live Activity** on the Lock Screen and in the **Dynamic Island** where the hardware has one; (4) keeps alarms alive through app background **and app termination**; (5) **breaks through Silent Mode and Focus** on every rung of the platform where that is possible, and otherwise **detects** them and reports through a callback; (6) **cancels any alarm immediately**. iOS 15.0 floor, Swift tools 6.0, Xcode ≥ 26.0 (iOS 26 SDK), strict concurrency, zero dependencies, no UIKit, no Combine, no `AnyView`, no type erasure, no `ObservableObject`.

---

## 1. Conformance language and conventions

- **MUST / MUST NOT / SHOULD / MAY** carry their RFC 2119 meaning. Every MUST is testable and is referenced by at least one test family in §10.
- **R-xx** = numbered requirement (§10). **I-xx** = invariant that holds for every value of a type at every observable moment. **D-xx** = delivery rule (§4.5). **T-xxx-n** = acceptance test family. **G<n>** = phase gate (§13).
- **Frozen** means: already decided, do not reopen during the build. A frozen item changes only through an Appendix C amendment that names the toolchain or platform fact forcing it.
- "Copy" means a new value; no public API mutates in place. "Chain" means a sequence of such copies: `Alarm.countdown("pasta", .minutes(10)).sound(.bundled("ding.mp3")).ringsUntilStopped()`.
- **No bags.** There are no `…Options`, `…Settings`, `…Configuration`, `…Policy` structs with public stored knobs anywhere in the public API. Knobs are chained verbs on the value they configure; modes go in front of verbs (`AlarmCenter.system.keepingAliveInBackground().schedule(alarm)`). The only multi-field public structs are **data snapshots** crossing a boundary (`Delivery`, `Audibility`, `Authorization`, `AlarmTicket`, `ScheduledAlarm`, `SoundAsset`, `HostManifest`, `ActivitySnapshot`, `PCMTrack`) and they are immutable from the outside and built by chaining or by the package.
- **Boundary protocols** exist only where the package meets code it does not own: the six service seams of §5 (Apple's notification center, AlarmKit, ActivityKit, the audio stack, the audibility probes, the wall clock), their composition `AlarmServices`, and `ActivityPresentation` (§8.2), which meets the host's Live Activity views. No other public protocol is introduced in v1.
- **No type erasure.** No `AnyView`, no `Any…` wrapper type, no `any P` existential in a public signature, no closure tables standing in for a protocol. Host-supplied types are generic parameters (`ZTronTimerActivity<Presentation>`); injected services are the generic parameter of the `package`-level engine (`Engine<Services: AlarmServices>`); the one process-wide `AlarmCenter` is a concrete value over `Engine<SystemServices>`. Apple's own existential-typed parameters (`(any LiveActivityIntent)?` in AlarmKit) are called from inside the AlarmKit rung only.
- **Grades.** An alarm is **alarm-grade** when it rings until stopped (`ringsUntilStopped()`), **chime-grade** when its sound plays once (default). The Clock app's timers and alarms are alarm-grade; its "repeat every N minutes" does not exist, so **periodic alarms are chime-grade in the background by construction** (D-6).
- **Rungs.** The delivery ladder (§4.5) is a total order of mechanisms; the engine always schedules on the highest rung the platform, the host's entitlements and the user's permissions allow, and never prompts the user from `schedule`.
- Time is `Foundation.Date` (wall clock) and `Span` (seconds, §4.2). The calendar is `Calendar.autoupdatingCurrent`.

---

## 2. Hard constraints

### 2.1 MUST NOT (CI-enforced by `scripts/bans.sh`, §12)

| Ban | Scope | Note |
|---|---|---|
| `import UIKit` | every target, tests and examples included | Background execution time comes from `ProcessInfo.performExpiringActivity` (Foundation, iOS 8.2); lifecycle from `@Environment(\.scenePhase)`; the notification delegate is installed from `App.init`; artwork is `CGImage` via ImageIO; the demo app is `@main App`. |
| `import Combine` | every target | `ObservableObject`, `@Published`, `@StateObject`, `@ObservedObject`, `@EnvironmentObject` are banned. State is `@State` + `@Binding`; streams are `AsyncStream`; views subscribe with `.task(id:)`. |
| `@Observable` / `import Observation` | every target | One state model for iOS 15 → latest. |
| `AnyView`, any `Any…` wrapper type, `any P` in a public signature | every target | §1 "No type erasure". `scripts/bans.sh` greps `AnyView`, `AnyPublisher`, `AnySequence`, `AnyHashable` in library sources and `: any ` / `(any ` / `[any ` in `public` lines, with two allowed files: `Sources/ZTronLiveActivities/Rungs/AlarmKitRung.swift` (AlarmKit's `(any LiveActivityIntent)?` argument) and `Examples/DemoApp/HostIntents.swift` (Apple's `AppIntentsPackage` declaration, Appendix D step 5). |
| `UIApplication`, `UIScreen`, `UIDevice`, `UIWindow`, `MPVolumeView`, representables | every target | Device model is never probed (§8.4); volume is never touched. |
| Third-party dependencies | package | CryptoKit (digests), ImageIO (artwork), AVFAudio, AudioToolbox, UserNotifications, ActivityKit, WidgetKit, AppIntents, AlarmKit, Intents are system frameworks. |
| Force unwraps, `try!`, `as!`, `fatalError` (except `switch` exhaustion the compiler proves unreachable), `precondition` on client data | library targets | Every bad input has a defined result (§4.7, §4.4). |
| Global mutable state, singletons, locks | library targets | **One exception, frozen:** `SystemEngine.shared` (§6.1), the single `Engine<SystemServices>` of a process, because it fronts Apple's process singletons (`UNUserNotificationCenter.current()`, `AlarmManager.shared`, `Activity<…>.activities`) and must own the notification delegate. Nothing else is static-mutable. |
| `Task.sleep`, the `Foundation.Timer` API (`Timer.scheduledTimer`, `Timer.publish`, `Timer(timeInterval`), `asyncAfter`, `usleep`, polling | library targets | Permitted only inside `Probes/SystemTimeSource.swift` (§5.6); the scheduler is re-armed by state changes, never by polling. Tests use fakes. The grep targets these API spellings, not the word "Timer" (`TimerActivityAttributes`, `ZTronTimerActivity` are legal names). |
| Private API names, `dlopen`, `NSClassFromString`, `NSSelectorFromString`, `objc_msgSend`, `performSelector` | every default build | Permitted only under `#if ZTRON_PRIVATE_ALARMS` inside `Sources/ZTronLiveActivities/Rungs/PrivateClockRung.swift` (§7.6). T-PRV-1 greps the **built** default binaries for `MobileTimer`, `MTAlarm`, `mobiletimerd`. |
| Underscored attributes (`@_exported`, `@_spi`, `@inline(__always)`) | library targets | Clients import the modules they use (§3.1). |
| Prompting the user from `schedule`, `cancel`, `stop`, `activate` | library targets | Only `requestAuthorization()` prompts (§6.3). |

### 2.2 MUST

- Platform floor **iOS 15.0**; `Package.swift` declares `.iOS(.v15)` and `.macOS(.v12)` (macOS only so the host test loop compiles `ZTronLiveActivitiesCore`; macOS is not a supported runtime, no macOS-specific code exists). The widget extension that hosts the Live Activity UI has its own deployment target ≥ 16.2 (Appendix D); the package itself compiles for 15 with every ActivityKit, AppIntents and AlarmKit use behind `@available`.
- **Swift tools version 6.0**, `swiftLanguageMode(.v6)`, strict concurrency complete, zero warnings on the 6.0 and newest 6.x toolchains. Built with **Xcode ≥ 26.0** (the iOS 26 SDK is required for `AlarmKit`; frozen: no `#if canImport(AlarmKit)`, one code path per gate). Every public type is `Sendable` except SwiftUI views and `ActivityPresentation` conformers' views.
- Every public declaration carries a DocC comment. The API-surface test (T-API-1) compares the module interfaces against §4.2, §5, §6.2, §8.1–§8.3, §9 and fails on any addition or removal.
- Every `#available` gate (§8.7, §9.3) has a fallback at the best parity the platform allows, and both branches are tested.
- `ZTronLiveActivitiesCore` is host-testable (`swift test` on macOS runs the model, the schedule maths, the slot budget, the sound pipeline through AVFAudio, and the engine with fake services). That is the cheap loop.
- Determinism: schedule maths (§4.3), slot allocation (§4.5) and sound digests (§4.4) give bit-identical results for the same inputs and the same injected `now` (R-23).
- The registry file format (§4.6) is versioned; a reader MUST reject an unknown major version with `AlarmError.registryIncompatible` and keep running with an empty registry.

### 2.3 Platform facts the design relies on (verified 2026-12-07 against the iOS 26.4 SDK in Xcode 26.4.1 unless marked ◊)

| # | Fact | Source | Consequence in this spec |
|---|---|---|---|
| F-1 | `AlarmKit` is `@available(iOS 26.0, *)`, `macCatalyst unavailable`. `AlarmManager.shared`; `schedule(id:configuration:) async throws -> Alarm`; `countdown/cancel/stop/pause/resume(id:) throws` (synchronous); `alarms: [Alarm] { get throws }`; `alarmUpdates`, `authorizationUpdates` async sequences; `authorizationState` ∈ {notDetermined, denied, authorized}; `requestAuthorization() async throws -> AuthorizationState`. | `AlarmKit.swiftinterface` | Rung A (§7.2). Cancel is synchronous → R-14 latency. |
| F-2 | `AlarmManager.AlarmError.maximumLimitReached` exists; the limit's value is not published. | same | `AlarmError.alarmLimitReached`; periodic alarms never materialise on rung A (D-6). |
| F-3 | `AlarmConfiguration<Metadata: AlarmMetadata>(countdownDuration:schedule:attributes:stopIntent:secondaryIntent:sound:)`, plus `.timer(duration:attributes:…)` and `.alarm(schedule:attributes:…)`. `sound: ActivityKit.AlertConfiguration.AlertSound` with `.default` and `.named(String)`. `stopIntent: (any LiveActivityIntent)?`. | same | AlarmKit sound mapping §4.4; stop intent §8.5. |
| F-4 | `Alarm.Schedule` = `.fixed(Date)` \| `.relative(Relative(time: Time(hour:minute:), repeats: .never \| .weekly([Locale.Weekday])))`. `Alarm.CountdownDuration(preAlert:postAlert:)`. `Alarm.State` ∈ {scheduled, countdown, paused, alerting}. `AlarmAttributes<M>(presentation:metadata:tintColor:)`, `AlarmAttributes.ContentState == AlarmPresentationState` (modes countdown / paused / alert). `AlarmPresentation(alert:countdown:paused:)`, `AlarmPresentation.Alert(title:stopButton:secondaryButton:secondaryButtonBehavior:)`, `AlarmButton(text:textColor:systemImageName:)`. | same | Schedule mapping §7.2; snapshot mapping §8.1. No arbitrary-interval recurrence exists on rung A. |
| F-5 | `ActivityKit`: `Activity.request(attributes:content:pushType:)` is `@available(iOS 16.2, *)`; the 16.1 `contentState:` form is deprecated in 16.2. `ActivityContent(state:staleDate:relevanceScore:)`. `ActivityState` ∈ {pending (26.0+), active, ended, dismissed, stale (16.2+)}. `end(_:dismissalPolicy:)` with `.default`, `.immediate`, `.after(Date)`. `ActivityAuthorizationInfo().areActivitiesEnabled` + `activityEnablementUpdates`. `ActivityAuthorizationError` includes `.visibility`, `.attributesTooLarge`, `.unsupported`, `.denied`, `.globalMaximumExceeded`, `.targetMaximumExceeded`. `request(…style:alertConfiguration:start:)` is 26.0+. | `ActivityKit.swiftinterface` | Live Activities gated at **16.2** (frozen; 16.1 excluded). `.visibility` ⇒ requests only while foreground (§8.6). Scheduled starts (`start:`) are **out of v1**. |
| F-6 | `WidgetKit`: `ActivityConfiguration(for:content:dynamicIsland:)` 16.1+; `ActivityViewContext.isStale` 16.2+; `DynamicIsland(expanded:compactLeading:compactTrailing:minimal:)` with `.widgetURL`, `.keylineTint`, `.contentMargins`; `DynamicIslandExpandedRegion(_ position: .leading/.trailing/.center/.bottom, priority:)`; `supplementalActivityFamilies` 18+. | `WidgetKit.swiftinterface` | §8.3–§8.4. Watch families out of v1. |
| F-7 | `AppIntents.LiveActivityIntent` is `@available(iOS 17.0, *)`; `AppIntentsPackage` with `static var includedPackages: [any AppIntentsPackage.Type]` lets a package vend intents. ◊ A `LiveActivityIntent` performs **in the app's process**, launching the app in the background when needed (WWDC23 10185, doc text). ◊ `Button(intent:label:)` in Live Activity views is iOS 17.0+. | `AppIntents.swiftinterface`; ◊ docs | Stop button on 17+ (§8.5); deep link fallback on 16.2–16.x. |
| F-8 | `WidgetBundleBuilder.buildLimitedAvailability` is `@available(iOS 16.1, *)` → `if #available(iOS 26, *) { … }` is legal inside a `WidgetBundle` body. | `SwiftUI.swiftinterface` | Host bundle wiring, Appendix D. |
| F-9 | `UNNotificationSound(named:)`: the file "must be in the Library/Sounds folder of the app's data container or the Library/Sounds folder of an app group data container. If the file is not found in a container, the system will look in the app's bundle." `criticalSoundNamed(_:withAudioVolume:)` 12+: "bypass the mute switch and Do Not Disturb". ◊ Sounds longer than 30 s are replaced by the default sound; accepted encodings: Linear PCM, MA4, µLaw, aLaw in aiff/wav/caf. | `UNNotificationSound.h`; ◊ docs | Sound pipeline §4.4: ≤ 29.5 s CAF in the **app container's** `Library/Sounds`, the one location both ordinary and critical sounds resolve from. |
| F-10 | `UNNotificationInterruptionLevel.timeSensitive` (15+): "May be presented during Do Not Disturb"; `UNAuthorizationOptionTimeSensitive` is deprecated in favour of the entitlement. `timeSensitiveSetting`, `criticalAlertSetting` are readable in `UNNotificationSettings`. ◊ The ringer switch is **not** bypassed by time-sensitive notifications. | `UNNotificationContent.h`, `UNUserNotificationCenter.h`, `UNNotificationSettings.h`; ◊ docs | Rung D breaks Focus, not Silent Mode (§4.5). |
| F-11 | "The number of pending notification requests that may be scheduled by an application at any one time is limited by the system." ◊ The limit is 64, soonest-firing kept. ◊ A repeating `UNTimeIntervalNotificationTrigger` needs `timeInterval ≥ 60` (runtime exception below). | `UNUserNotificationCenter.h`; ◊ docs | Slot budget §4.5 (56 reserved), D-7. |
| F-12 | `UNNotificationActionOptions`: an action without `.foreground` launches the app **in the background** to handle the response. | `UNNotificationAction.h` | Stop action cancels bursts with the app dead (§7.1). |
| F-13 | `INFocusStatusCenter` (Intents, 15+): `.default`, `focusStatus.isFocused: Bool?`, `authorizationStatus`, `requestAuthorization`. ◊ Requires the Communication Notifications entitlement `com.apple.developer.usernotifications.communication` and `NSFocusStatusUsageDescription`. | `INFocusStatusCenter.h`; ◊ docs | Focus probe §7.5. |
| F-14 | SwiftUI: `Text(timerInterval:pauseTime:countsDown:showsHours:)` and `ProgressView(timerInterval:countsDown:…)` are iOS 16.0+; `Image(_ cgImage:scale:orientation:label:)` exists in SwiftUICore; `Text(_ date: Date, style: .timer)` is iOS 14+. | `SwiftUICore.swiftinterface`, `SwiftUI.swiftinterface` | Live Activity countdowns update without the app; in-app `AlarmCountdown` gate §9.3. |
| F-15 | `ProcessInfo.performExpiringActivity(withReason:using:)` iOS 8.2+. `BackgroundTasks` 13+. `AVAudioSession` categories `.playback`, `.ambient`, `.soloAmbient`; options `.mixWithOthers`, `.duckOthers`. `AudioServicesPlaySystemSoundWithCompletion` exists. | Foundation, BackgroundTasks, AVFAudio, AudioToolbox headers | §6.4, §7.4, §7.5. |
| F-16 | ◊ `.playback` ignores the ringer switch; `.ambient`/`.soloAmbient` honour it. ◊ There is no public API for the ringer switch state (QA1417); the timing of a system sound's completion is the only observable (muted ⇒ immediate completion). | ◊ docs, forum thread 649638 | Rung E rings through Silent Mode; probe §7.5 with `.unknown` as a first-class answer. |
| F-17 | ◊ A Live Activity may run for 8 hours, then stays on the Lock Screen up to 4 more hours; attributes + content state are capped at **4 KB**; images must come from the extension bundle or an App Group container. | ◊ docs | §8.1 caps; §8.6 window. |
| F-18 | ◊ Forum reports on AlarmKit (iOS 26.0–26.5, 27.0 beta): `.named` sometimes required the `.caf` extension; a `Library/Sounds` file did not play on 26 betas; custom sounds "shorter than 30 seconds" recommended; a dense sequence of alarms fired late or not at all on a locked device; there is no API to end audible alerting without user interaction; alerts ring until dismissed. | threads 836432, 788836, 814732, 852856, 825427 | Rung A sound probe (§7.2, G6); D-6; `Delivery.timeoutEnforced == false` on rung A. |
| F-19 | ◊ The Clock app talks to `mobiletimerd` through `MobileTimer.framework` under the private entitlement `com.apple.private.mobiletimerd`; no stub of that framework ships in the public SDK (checked). | blog "ADHD vs AlarmKit"; SDK listing | Rung B is dynamic-lookup only, sideload-only, probe-first (§7.6). |

---

## 3. Package layout

### 3.1 Products and dependencies

| Product (= target) | Depends on | Imports allowed | Linked by | Role |
|---|---|---|---|---|
| `ZTronLiveActivitiesCore` | – | Foundation, AVFAudio, CryptoKit | app (model types), tests | `Alarm` chain, schedule maths, sound pipeline, slot budget, registry, boundary protocols, `Engine` (`package`). Host-testable. |
| `ZTronLiveActivitiesActivity` | Core | Foundation, ActivityKit, AppIntents, AlarmKit, ImageIO, CoreGraphics | app **and** widget extension | `TimerActivityAttributes`, `ZTronAlarmMetadata`, `ActivitySnapshot`, `StopAlarmIntent`, `ZTronLiveActivitiesIntents`, artwork store. |
| `ZTronLiveActivitiesWidget` | Core, Activity | SwiftUI, WidgetKit, ActivityKit, AlarmKit, AppIntents | widget extension | `ActivityPresentation`, `CountdownPresentation`, `ZTronTimerActivity<P>`, `ZTronAlarmKitActivity<P>`. |
| `ZTronLiveActivities` | Core, Activity | SwiftUI, UserNotifications, ActivityKit, AlarmKit, AppIntents, AVFAudio, AudioToolbox, Intents, ObjectiveC (Private rung only) | app | `AlarmCenter`, the system services (rungs A–E, presenter, ringer, probes), SwiftUI modifiers, `AlarmCountdown`. |

Frozen: no umbrella re-export. The app writes `import ZTronLiveActivitiesCore` for `Alarm` and friends and `import ZTronLiveActivities` for `AlarmCenter` and the modifiers; the widget extension writes `import ZTronLiveActivitiesWidget` (and `ZTronLiveActivitiesActivity` when it needs `ActivitySnapshot` in a custom presentation). The **private rung** is not a product: `Package.swift` adds `.define("ZTRON_PRIVATE_ALARMS")` to `ZTronLiveActivities` when `Context.environment["ZTRON_PRIVATE_ALARMS"] == "1"`, exactly as ZTronPopoverKit gates its UIKit bridge. Default builds contain no private API text (T-PRV-1).

**Host obligations** (verified by the demo app, Appendix D): a Widget Extension target (deployment ≥ 16.2) that lists `ZTronTimerActivity` and, under `if #available(iOS 26, *)`, `ZTronAlarmKitActivity`; `NSSupportsLiveActivities = YES`; `NSAlarmKitUsageDescription` (for rung A); the Time Sensitive Notifications capability (rung D breaks Focus only with it); optionally the Critical Alerts entitlement (rung C, declared to the package with `AlarmCenter.system.withCriticalAlerts()`), the Communication Notifications capability + `NSFocusStatusUsageDescription` (Focus probe), an App Group named in Info.plist key `ZTronLiveActivitiesAppGroup` in **both** app and extension (artwork only), a URL scheme named in `ZTronLiveActivitiesURLScheme` (16.x Stop deep link), `UIBackgroundModes: audio` only if `keepingAliveInBackground()` is used, and `AppIntentsPackage` wiring for `ZTronLiveActivitiesIntents`.

### 3.2 Repository tree (frozen; one file < 300 lines, split by this manifest)

```
Package.swift
SPEC.md  CLAUDE.md  README.md  BLOCKERS.md (on demand)  coverage-exclusions.md (P9)
Sources/
  ZTronLiveActivitiesCore/
    Model/AlarmID.swift  Model/Span.swift  Model/Weekday.swift
    Model/Schedule.swift              # Schedule, Bound
    Model/Alarm.swift                 # the chained value (§4.2)
    Model/AlarmSound.swift  Model/PCMTrack.swift
    Model/Delivery.swift              # DeliveryRung, Delivery, Audibility, Authorization
    Model/AlarmEvent.swift            # AlarmEvent, StopSource, LiveActivityStatus
    Model/AlarmTicket.swift  Model/AlarmError.swift  Model/HostManifest.swift
    Model/ScheduledAlarm.swift        # ScheduledAlarm, Occurrence, SoundAsset (boundary snapshots)
    Schedule/Occurrences.swift        # pure occurrence maths (§4.3)
    Schedule/SlotBudget.swift         # allocation (§4.5)
    Sound/SoundPipeline.swift         # decode / render / trim / write CAF (§4.4)
    Sound/SoundDigest.swift  Sound/SoundStore.swift
    Boundary/ClockBackend.swift  Boundary/NotificationScheduling.swift  Boundary/ActivityPresenting.swift
    Boundary/AlarmRinger.swift  Boundary/AudibilityProbing.swift  Boundary/TimeSource.swift
    Boundary/AlarmServices.swift      # composition protocol (§5.7)
    Engine/Engine.swift               # package actor Engine<Services> (§6.1)
    Engine/Ladder.swift               # rung selection D-1…D-9
    Engine/Materializer.swift         # occurrences → backend calls
    Engine/Scheduler.swift            # in-process fire loop over TimeSource
    Engine/Registry.swift             # persistence (§4.6)
    Engine/Reconciler.swift           # launch / foreground reconciliation
    Engine/EventBus.swift             # AsyncStream fan-out
    Engine/IntentMailbox.swift        # package: Notification.Name + userInfo keys for the in-process stop request (§8.5)
  ZTronLiveActivitiesActivity/
    TimerActivityAttributes.swift  ZTronAlarmMetadata.swift
    ActivitySnapshot.swift            # + ActivityPhase, mapping from both attribute types (§8.1)
    ArtworkStore.swift                # App Group files, ImageIO decode with pixel cap
    Intents/StopAlarmIntent.swift  Intents/IntentsPackage.swift
  ZTronLiveActivitiesWidget/
    ActivityPresentation.swift        # the host-facing protocol (§8.2)
    CountdownPresentation.swift       # default presentation (§8.2)
    TimerActivityWidget.swift         # ZTronTimerActivity<P> (§8.3)
    AlarmKitActivityWidget.swift      # ZTronAlarmKitActivity<P> (§8.3)
    Regions.swift                     # DynamicIsland assembly from a presentation (§8.4)
    Snapshotting.swift                # ActivitySnapshot inits from ActivityViewContext (both attribute types, §8.1)
  ZTronLiveActivities/
    AlarmCenter.swift                 # the public value (§6.2)
    SystemEngine.swift                # the one engine (§6.1)
    SystemServices.swift              # AlarmServices conformance over the system rungs
    Rungs/NotificationRung.swift      # UserNotifications (C, D) (§7.1)
    Rungs/NotificationDelegate.swift  # UNUserNotificationCenterDelegate object + forwarding (§7.1)
    Rungs/AlarmKitRung.swift          # A (§7.2)
    Rungs/ClockBackends.swift         # SystemClockBackend: A / B / none dispatch
    Rungs/PrivateClockRung.swift      # B, entirely under #if ZTRON_PRIVATE_ALARMS (§7.6)
    Presenter/ActivityKitPresenter.swift   # (§7.3)
    Ringer/AudioRinger.swift  Ringer/AudioSessionLease.swift  Ringer/KeepAlive.swift   # E (§7.4)
    Probes/SilentModeProbe.swift  Probes/FocusProbe.swift  Probes/SystemTimeSource.swift   # (§7.5)
    SwiftUI/AlarmCenterEnvironment.swift  SwiftUI/AlarmModifier.swift  SwiftUI/EventModifiers.swift
    SwiftUI/AudibilityModifier.swift  SwiftUI/AlarmCountdown.swift   # (§9)
    Resources/ztron-default.caf  Resources/ztron-probe-silent.caf   # default chime (2 s), probe tone (0.5 s silence)
Tests/
  ZTronLiveActivitiesCoreTests/      # host: model, maths, budget, pipeline (fixture mp3/wav), engine with Fakes/
  ZTronLiveActivitiesActivityTests/  # simulator: snapshot mapping, payload size, artwork
  ZTronLiveActivitiesWidgetTests/    # simulator: presentations render (ImageRenderer), region assembly
  ZTronLiveActivitiesTests/          # simulator: rungs C/D/E, presenter, modifiers, delegate, deep links; 26.4 leg: rung A
Examples/DemoApp/                    # P10: app + widget extension (xcodegen); timer, clock alarm, interval trainer
Documentation/API/*.txt              # P9: interface digests (CI job 7); Documentation/probes.md (Appendix E results)
scripts/bans.sh  scripts/coverage-gate.sh  scripts/api-surface.sh  scripts/binary-strings.sh
.github/workflows/ci.yml
```

---

## 4. Core model (`ZTronLiveActivitiesCore`)

### 4.1 Identity and value semantics

- `AlarmID` is a host-chosen `String` (`"pasta"`), or `.unique()` (a UUID string). It is the only identity: notification request identifiers (`ztron.<id>.<occurrence>.<burst>`), AlarmKit ids (`AlarmID.alarmKitUUID`, the UUID whose 16 bytes are the first 16 bytes of SHA-256(`rawValue`) with version nibble 8 and variant bits 10, so the mapping is deterministic and reversible through the registry), Live Activity attributes and the registry key all derive from it. Re-scheduling an id that is already scheduled **replaces** the alarm (cancel then schedule, one `.cancelled` then one `.scheduled` event).
- `Alarm` is a value. Every verb returns a copy; two alarms built by the same chain are `==`. `Alarm` is `Hashable` and `Sendable`, **not** `Codable` (a `.pcm` sound may hold a million samples; the registry stores `ScheduledAlarm` with a `SoundAsset` digest instead, §4.6).
- `AlarmCenter` is a value wrapping the engine; copies made by its mode verbs (`keepingAliveInBackground()`) share the engine and differ only in the mode flags they stamp on alarms scheduled through them.

### 4.2 Types (public surface, frozen)

```swift
public struct AlarmID: Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String                     // non-empty; ≤ 128 UTF-8 bytes (longer is truncated, I-1)
    public init(_ rawValue: String)
    public static func unique() -> AlarmID          // UUID string
    public var alarmKitUUID: UUID { get }           // §4.1
}

public struct Span: Hashable, Sendable, Codable, Comparable, AdditiveArithmetic {
    public let seconds: TimeInterval                // finite, ≥ 0 (negative or non-finite sanitised to 0)
    public static func seconds(_ s: TimeInterval) -> Span
    public static func minutes(_ m: Double) -> Span
    public static func hours(_ h: Double) -> Span
    public static let zero: Span
}

public enum Weekday: Int, Hashable, Sendable, Codable, CaseIterable { case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday }   // Calendar numbering

public enum Bound: Hashable, Sendable, Codable { case never, count(Int), date(Date) }   // count < 1 behaves as count(1)

public enum Schedule: Hashable, Sendable, Codable {
    case countdown(Span)                                   // fires once, `span` after scheduling (span 0 → fires immediately)
    case fixed(Date)                                       // fires once at the date (past date → AlarmError.pastDate)
    case clock(hour: Int, minute: Int, repeatsOn: Set<Weekday>)   // next matching wall-clock time; empty set = once, else weekly on those days
    case periodic(every: Span, from: Date?, until: Bound)  // occurrences from + k·every, k ≥ 1; from nil = scheduling time; every < 1 s → 1 s
}

public enum Ringing: Hashable, Sendable, Codable { case once; case untilStopped(timeout: Span) }   // timeout clamped to 10 s … 10 min

public enum AlarmSound: Hashable, Sendable {
    case system                                            // platform default alert sound; in-process: the package's bundled chime
    case bundled(String)                                   // file name with extension in Bundle.main (mp3, m4a, wav, aiff, caf)
    case file(URL)                                         // any readable audio file URL
    case pcm(PCMTrack)                                     // rendered in code
    case prepared(SoundAsset)                              // an asset the package already prepared (§4.4); what restored tickets report for .pcm sounds
}

public struct HostManifest: Hashable, Sendable {           // what the app module reads once from Bundle.main; tests build it directly
    public let supportsLiveActivities: Bool                // NSSupportsLiveActivities
    public let hasAlarmKitUsageDescription: Bool           // NSAlarmKitUsageDescription
    public let hasFocusUsageDescription: Bool              // NSFocusStatusUsageDescription
    public let hasAudioBackgroundMode: Bool                // UIBackgroundModes contains "audio"
    public let urlScheme: String?                          // ZTronLiveActivitiesURLScheme
    public let appGroup: String?                           // ZTronLiveActivitiesAppGroup
    public init(supportsLiveActivities: Bool, hasAlarmKitUsageDescription: Bool, hasFocusUsageDescription: Bool,
                hasAudioBackgroundMode: Bool, urlScheme: String?, appGroup: String?)
}

public struct PCMTrack: Hashable, Sendable {
    public let sampleRate: Double                          // 8 000 … 48 000, default 44 100
    public let channels: Int                               // 1 or 2
    public let samples: [Float]                            // interleaved, clamped to −1…1 on write
    public var duration: Span { get }
    public static func mono(sampleRate: Double = 44_100) -> PCMTrack
    public static func stereo(sampleRate: Double = 44_100) -> PCMTrack
    public func appending(_ samples: [Float]) -> PCMTrack
    public func appendingSine(frequency: Double, duration: Span, amplitude: Float = 0.5) -> PCMTrack
    public func appendingSilence(_ duration: Span) -> PCMTrack
    public func repeated(_ times: Int) -> PCMTrack          // times < 1 → unchanged
}

public struct Alarm: Hashable, Sendable, Identifiable {
    public let id: AlarmID
    public var schedule: Schedule { get }
    public var title: String { get }                       // default "" ; ≤ 120 characters kept (I-2)
    public var subtitle: String { get }                    // default ""
    public var sound: AlarmSound { get }                   // default .system
    public var ringing: Ringing { get }                    // default .once
    public var wantsLiveActivity: Bool { get }             // default false
    public var artworkName: String? { get }                // default nil; a name stored with AlarmCenter.storeArtwork(_:named:)
    // constructors — the mode is the verb
    public static func countdown(_ id: AlarmID = .unique(), _ span: Span) -> Alarm
    public static func at(_ id: AlarmID = .unique(), _ date: Date) -> Alarm
    public static func at(_ id: AlarmID = .unique(), hour: Int, minute: Int) -> Alarm      // .clock(…, repeatsOn: [])
    public static func every(_ id: AlarmID = .unique(), _ interval: Span) -> Alarm          // .periodic(every:, from: nil, until: .never)
    // chain
    public func titled(_ title: String) -> Alarm
    public func subtitled(_ subtitle: String) -> Alarm
    public func sound(_ sound: AlarmSound) -> Alarm
    public func ringsUntilStopped(timeout: Span = .minutes(2)) -> Alarm
    public func ringsOnce() -> Alarm
    public func weekly(_ days: Weekday...) -> Alarm        // only meaningful on .clock; on other schedules a no-op (I-3)
    public func starting(at date: Date) -> Alarm           // .periodic: from; .countdown: converts to .fixed(date + span); others no-op
    public func ending(at date: Date) -> Alarm             // .periodic: until .date; others no-op
    public func occurrences(_ count: Int) -> Alarm         // .periodic: until .count; others no-op
    public func liveActivity() -> Alarm
    public func noLiveActivity() -> Alarm
    public func artwork(_ name: String?) -> Alarm
}

public enum DeliveryRung: Int, Hashable, Sendable, Codable, Comparable {   // ascending guarantee
    case inProcessOnly = 0, notification, criticalNotification, privateClock, alarmKit
}

public struct Delivery: Hashable, Sendable, Codable {
    public let rung: DeliveryRung
    public let survivesTermination: Bool                   // false only for .inProcessOnly
    public let breaksThroughSilentMode: Bool               // guaranteed by the rung while the app is dead
    public let breaksThroughFocus: Bool
    public let customSoundInBackground: Bool               // false when the rung can only play the system sound (§4.4 table)
    public let timeoutEnforced: Bool                       // false on .alarmKit / .privateClock (F-18)
    public let precision: Span                             // .seconds(1), or .minutes(1) on .privateClock (§7.6)
    public let burstCount: Int                             // notifications materialised per ring (C/D), 1 for chimes, 0 for A/B/E
    public let materializedOccurrences: Int                // how many future occurrences hold a system slot right now
}

public struct Audibility: Hashable, Sendable {
    public enum SilentMode: Hashable, Sendable { case on, off, unknown }
    public enum Focus: Hashable, Sendable { case active, inactive, unknown, notAuthorized }
    public let silentMode: SilentMode
    public let focus: Focus
    public let probedAt: Date
    public var notificationsAreAudible: Bool { get }       // silentMode != .on
}

public struct Authorization: Hashable, Sendable {
    public enum Status: Hashable, Sendable { case notDetermined, denied, authorized, provisional, restricted, unavailable }
    public let notifications: Status                       // alert + sound
    public let timeSensitive: Status                       // .unavailable when the host lacks the capability
    public let criticalAlerts: Status                      // .unavailable when the host lacks the entitlement
    public let alarms: Status                              // AlarmKit; .unavailable below iOS 26 or without NSAlarmKitUsageDescription
    public let liveActivities: Status                      // .unavailable below 16.2 or without NSSupportsLiveActivities
    public let focusStatus: Status                         // INFocusStatusCenter
    public var bestRung: DeliveryRung { get }              // the rung an alarm-grade one-shot would get now (D-1…D-5)
}

public enum StopSource: Hashable, Sendable, Codable { case user, host, timeout, nextOccurrence }
public enum LiveActivityStatus: Hashable, Sendable { case requested(id: String), deferred(reason: String), updated, ended, unavailable(reason: String) }

public enum AlarmEvent: Hashable, Sendable {
    case scheduled(Delivery)
    case fired(occurrence: Int, at: Date)                  // occurrence is 1-based
    case ringing(occurrence: Int)                          // in-process ringer or AlarmKit `.alerting` observed
    case stopped(StopSource)
    case cancelled
    case completed                                         // no occurrence left
    case degraded(from: DeliveryRung, to: DeliveryRung, reason: String)
    case liveActivity(LiveActivityStatus)
    case failed(AlarmError)                                // a schedule or re-materialisation failed (also thrown to a programmatic caller)
}

public struct AlarmTicket: Hashable, Sendable, Identifiable {
    public let id: AlarmID
    public let alarm: Alarm
    public let delivery: Delivery
    public let scheduledAt: Date
    public let nextFireDate: Date?                         // nil once completed
    public let occurrences: [Date]                         // materialised future dates (≤ budget share)
    public let liveActivityID: String?
}

public enum AlarmError: Error, Hashable, Sendable {
    case pastDate(Date)
    case soundUnreadable(String)                           // description of the failing source
    case budgetExhausted(remaining: Int)                   // not even one notification slot
    case alarmLimitReached                                 // AlarmKit maximumLimitReached (F-2) after the fallback also failed
    case notActivated                                      // schedule before activate()
    case registryIncompatible(version: Int)
    case backend(String)                                   // any other system failure, message preserved
}
```

Rules:
- Every chain verb that does not apply to the schedule kind is a documented no-op (I-3), never an error; the `Delivery` snapshot and the `.degraded` event say what the platform did with the request.
- `ringsUntilStopped()` on a `.periodic` alarm: each occurrence rings until stopped, until `timeout`, or until one second before the next occurrence, whichever comes first (`StopSource.nextOccurrence`); in the background it is delivered chime-grade (D-6).

### 4.3 Schedule maths (`Schedule/Occurrences.swift`, pure, R-23)

`Occurrences.next(after now: Date, for schedule: Schedule, scheduledAt: Date, calendar: Calendar, limit: Int) -> [Date]` returns the first `limit` occurrences strictly after `now`.

- `.countdown(s)` → `[scheduledAt + s]` if > now, else `[]`.
- `.fixed(d)` → `[d]` if > now, else `[]`.
- `.clock(h, m, days)` → `calendar.nextDate(after: now, matching: DateComponents(hour: h, minute: m, second: 0), matchingPolicy: .nextTimePreservingSmallerComponents, repeatedTimePolicy: .first, direction: .forward)` iterated; when `days` is non-empty only dates whose `calendar.component(.weekday)` ∈ `days` count; an hour/minute outside 0…23 / 0…59 is clamped. One-shot (`days` empty) returns one date. DST: a non-existent local time (spring forward) resolves to the next existing minute; a repeated time (fall back) fires at its first occurrence.
- `.periodic(e, from, until)` → `f = from ?? scheduledAt`; occurrences `f + k·e` for `k ≥ 1`; occurrences ≤ now are skipped (they still count against `.count`); `.date(d)` stops at the last occurrence ≤ d; `.count(n)` stops after the n-th occurrence overall.
- All maths is on `Date` with `TimeInterval` arithmetic except `.clock`, which is calendar-based. No `Timer`, no `Task.sleep` here.

### 4.4 Sound pipeline (`Sound/*`, AVFAudio only, host-testable)

`SoundPipeline.prepare(_ sound: AlarmSound, in store: SoundStore) throws -> SoundAsset`

```swift
public struct SoundAsset: Hashable, Sendable, Codable {
    public let digest: String                 // 16 hex chars of SHA-256 over the source bytes (file/bundled) or the PCM samples; "system" for .system
    public let notificationFileName: String?  // "ztron-<digest>.caf" in Library/Sounds; nil for .system
    public let playbackURL: URL?              // full-length file for in-process playback; nil for .system (package chime is used)
    public let duration: Span                 // full length
    public let notificationDuration: Span     // ≤ 29.5 s
    public let bundledFileName: String?       // for .bundled sounds already in caf/wav/aiff form (rung A2, §4.5)
}
```

Rules (frozen):
1. **Decode** `.bundled`/`.file` with `AVAudioFile(forReading:)` (mp3, m4a, wav, aiff, caf). Failure → `AlarmError.soundUnreadable`. `.pcm` is taken as-is after clamping samples to −1…1; `sampleRate` outside 8 000…48 000 is clamped; `channels` outside 1…2 → 1.
2. **Notification variant:** Linear PCM 16-bit little-endian, source channel count, source sample rate (≤ 48 kHz, resampled with `AVAudioConverter` otherwise), **trimmed to 29.5 s** when longer, with a 50 ms linear fade-out at the cut, written as CAF to `<storage>/Library/Sounds/ztron-<digest>.caf`, where `<storage>` is `AlarmServices.storageURL` — the **app's own container** (the one place both `UNNotificationSound(named:)` and `criticalSoundNamed(_:)` resolve from, F-9). The App Group is never used for sounds.
3. **Playback variant** (in-process ringing, any length): `.bundled`/`.file` play from their own URL; `.pcm` is written once as `<storage>/Library/Application Support/ZTronLiveActivities/Sounds/<digest>.caf` (Linear PCM float32). `.prepared(asset)` is accepted as-is after checking the files exist (missing ⇒ `soundUnreadable`).
4. **`.system`:** notification `UNNotificationSound.default` (or `.defaultCritical`), AlarmKit `.default`, in-process the package's `ztron-default.caf` (2 s chime, from `Bundle.module`) looped.
5. **Idempotence:** the same source yields the same digest and no new file; `prepare` on an existing digest is O(1) after a `stat`.
6. **GC:** at `activate()`, files in both folders whose digest no alarm in the registry references are deleted (T-SND-4).
7. **Per-rung mapping** of a prepared asset (what plays while the app is dead):

| Rung | Background sound | `customSoundInBackground` |
|---|---|---|
| A — AlarmKit | **A1**: `.named(notificationFileName)` if the G6 probe shows `Library/Sounds` is honoured; else **A2**: `.named(bundledFileName)` when the sound is `.bundled` in caf/wav/aiff; else `.default` | A1/A2 true, else false |
| B — private clock | system tone (v1) | false |
| C — critical notification | `UNNotificationSound.criticalSoundNamed(notificationFileName, withAudioVolume: 1.0)` | true |
| D — notification | `UNNotificationSound(named: notificationFileName)` | true |
| E — in process | not applicable (app alive: full track, looped for alarm-grade) | – |

When the app is alive at fire time, rung E always plays the **full** track and the notification's own sound is suppressed (§6.4), so the 30 s limit only governs the dead-app case.

### 4.5 Delivery ladder (`Engine/Ladder.swift`, rules D-1…D-9)

Rungs, ascending: **E** in-process (`AlarmRinger`), **D** time-sensitive local notification, **C** critical local notification, **B** private clock (≤ 16.4, opt-in build), **A** AlarmKit (≥ 26). E is not an alternative to A–D: it is **always layered on top** whenever the app is alive at fire time, and it is the *only* mechanism when nothing else is permitted.

- **D-1 Selection.** For an alarm-grade `.countdown`/`.fixed`/`.clock` alarm the engine takes the highest rung whose eligibility holds: A ⇔ iOS ≥ 26 ∧ `Authorization.alarms == .authorized`; B ⇔ built with `ZTRON_PRIVATE_ALARMS` ∧ `ProcessInfo.operatingSystemVersion ≤ 16.4` ∧ the §7.6 probe passed in this process; C ⇔ the center is in `withCriticalAlerts()` mode ∧ `notifications == .authorized` ∧ `criticalAlerts == .authorized`; D ⇔ `notifications ∈ {authorized, provisional}`; else E (`.inProcessOnly`).
- **D-2 Chime-grade one-shots** (`ringing == .once`) skip A and B: an AlarmKit or Clock alarm demands dismissal (F-18); they take C, D or E.
- **D-3 Guarantees** reported in `Delivery`: A, B, C → `breaksThroughSilentMode = breaksThroughFocus = true`; D → silent `false`, focus `true` iff `Authorization.timeSensitive == .authorized`; E → both `false` (they are true while the app is alive, which `Delivery` never promises). `survivesTermination` is false only for E. `timeoutEnforced` false on A and B. Presentation differs by rung and is not a guarantee: A and B show the system's full-screen alarm UI with its Stop button; C and D show a notification banner (with the `ZTRON_STOP` action) plus the Live Activity; E shows whatever the host's foreground UI shows plus the Live Activity.
- **D-4 Never prompt.** `schedule` never requests permission; `Authorization.Status.notDetermined` counts as not eligible. The host calls `requestAuthorization()` first (§6.3).
- **D-5 Degradation is an event.** When a rung becomes ineligible later (permission revoked, AlarmKit `maximumLimitReached`, Live Activities disabled) the engine re-materialises on the next eligible rung at the next reconciliation and emits `.degraded(from:to:reason:)`. `alarmLimitReached` is thrown only if the fallback to C/D/E also fails.
- **D-6 Periodic alarms** never use A or B (F-2, F-18). Bounded (`.count`/`.date`) or `every < 60 s` → materialised as **individual one-shot requests** on C/D up to the budget share, topped up at every in-process fire and every reconciliation; with the app dead the chain runs out after the materialised span (documented; `Delivery.rung` is still C/D because termination is survived for that span). Unbounded with `every ≥ 60 s` → **one repeating** `UNTimeIntervalNotificationTrigger(timeInterval: every, repeats: true)`, which fires `every` seconds after it is added and then every interval: when `from == nil` it is added at scheduling time (the phase origin), so it is exactly aligned; when `from` is in the future, occurrences are materialised as one-shots (look-ahead share) until the engine is alive **at an occurrence instant** (an in-process fire), at which moment it adds the repeating trigger — aligned to within the fire lateness — and removes the one-shots. `materializedOccurrences` reports 1 while the repeating trigger stands.
- **D-7 Slot budget.** The package reserves **56** of the system's 64 pending requests (F-11), leaving 8 to the host. Shares: alarm-grade one-shot burst `b = min(ceil(timeout / notificationDuration), 8)`; chime one-shot 1; `.clock` weekly `|days|` calendar triggers (repeating, ≤ 7); periodic look-ahead `min(remaining, 24)`. Allocation is greedy by **fire date** across all alarms (soonest first), re-planned on every materialisation. A new alarm that cannot get one slot throws `budgetExhausted(remaining:)`. Bursts shrink before periodic look-aheads do (alarm-grade first).
- **D-8 Bursts.** An alarm-grade ring on C/D is `b` requests spaced `notificationDuration` apart (≤ 30 s), identifiers `ztron.<id>.<occurrence>.<k>`, same `threadIdentifier = "ztron.<id>"`, category `ZTRON_ALARM`, interruption level `.timeSensitive` (D) or `.critical` sound (C), `relevanceScore = 1`. Stopping cancels the remaining `k`.
- **D-9 Live Activity.** Independent of the rung: requested when `wantsLiveActivity`, iOS ≥ 16.2, `liveActivities == .authorized`, the app is foreground (F-5 `.visibility`), and the next fire is ≤ 8 h away (F-17); otherwise deferred to the next reconciliation that meets the conditions (event `.liveActivity(.deferred(reason:))`). On rung A the system owns the activity through `ZTronAlarmKitActivity` and shows it for every countdown whether or not `wantsLiveActivity` is set (platform behaviour; `noLiveActivity()` has no effect on rung A); the engine requests no ActivityKit activity of its own (no duplicates).

### 4.6 Persistence and reconciliation (`Engine/Registry.swift`, `Engine/Reconciler.swift`)

- The registry is `<storage>/Library/Application Support/ZTronLiveActivities/registry.json` (app container, `AlarmServices.storageURL`), `{"version": 1, "alarms": [ScheduledAlarm]}`, written atomically (`.atomic`) after every mutation, read once at `activate()`. The widget extension never reads it (everything it shows travels in the activity attributes) and intents run in the app process, so no shared location is needed.
- `ScheduledAlarm` (public, `Codable`) = the alarm's fields (`id`, `schedule`, `title`, `subtitle`, `ringing`, `wantsLiveActivity`, `artworkName`) with the sound stored as `SoundAsset` — on restore the ticket's `alarm.sound` is `.prepared(asset)` for a `.pcm` source and the original `.system`/`.bundled`/`.file` otherwise — plus `scheduledAt`, `delivery`, `occurrences: [Occurrence]` (date, index, `requestIdentifiers`, `fired: Bool`), `liveActivityID`, `alarmKitID`, mode flags (`keepAlive`, `criticalAlerts`).
- **Reconciliation** (at `activate()`, at every foreground, after every in-process fire, and on `reconcile()`): (1) drop alarms whose occurrences are all in the past and emit `.completed`; (2) `getDeliveredNotifications` → for each `ztron.<id>.<n>.0` delivered while the app was dead emit `.fired(n, at: date)` once (flag `fired`), remove the delivered siblings `k > 0`; (3) `getPendingNotificationRequests` → re-materialise missing requests, top up periodic look-aheads, re-plan the budget; (4) on 26+, `AlarmManager.shared.alarms` → an alarm missing from the system but present in the registry was stopped or cancelled by the user: emit `.stopped(.user)`/`.completed`; (5) on 16.2+, `Activity<TimerActivityAttributes>.activities` → end orphans, request deferred ones when foreground; (6) sound GC. Reconciliation is idempotent (T-ENG-6).
- A `.fired` for an occurrence is emitted **exactly once** across in-process fire, AlarmKit `.alerting`, delivered-notification discovery and user Stop (I-6).

### 4.7 Invariants

- **I-1** `AlarmID.rawValue` is non-empty and ≤ 128 UTF-8 bytes; `Span.seconds` is finite and ≥ 0; `PCMTrack.samples.count % channels == 0`.
- **I-2** `title`/`subtitle` ≤ 120 characters, `artworkName` ≤ 64 (truncated at construction), so `TimerActivityAttributes` + `ContentState` encode under 4 KB (T-ACT-2).
- **I-3** Chain verbs are total: every verb on every schedule kind returns a value; inapplicable verbs return `self`.
- **I-4** Registry occurrences are strictly increasing in date and each holds ≤ `burstCount` request identifiers.
- **I-5** The engine never holds more than 56 pending request identifiers of its own (checked against `getPendingNotificationRequests` in T-BUD-3).
- **I-6** Exactly one `.fired` per occurrence; `.stopped`/`.cancelled`/`.completed` terminate an occurrence or alarm exactly once.
- **I-7** `Delivery.rung` of a ticket equals the rung whose system objects exist for that alarm (an AlarmKit alarm exists ⇔ rung A; `k` pending requests exist ⇔ C/D with `burstCount == k` for the next occurrence).

---

## 5. Boundary protocols (`ZTronLiveActivitiesCore/Boundary/`)

Each protocol has exactly the requirements listed. **Evolution rule (frozen):** a later version adds requirements only with a default implementation in a protocol extension. Conformers are value or reference types owned by the app module (`SystemServices`) or by tests (`FakeServices`); the engine is generic over the composition and never stores an existential.

### 5.1 `ClockBackend` — rungs A and B

```swift
public protocol ClockBackend: Sendable {
    var rung: DeliveryRung? { get async }                               // .alarmKit, .privateClock, or nil when unavailable in this process
    func authorization() async -> Authorization.Status
    func requestAuthorization() async -> Authorization.Status
    func schedule(_ alarm: ScheduledAlarm, sound: SoundAsset) async throws   // one-shot or weekly only (D-6); throws AlarmError
    func cancel(_ id: AlarmID) throws                                    // synchronous (F-1)
    func stop(_ id: AlarmID) throws                                      // stop alerting, keep weekly recurrence
    var updates: AsyncStream<ClockBackendUpdate> { get }                // .alerting(id) | .removed(id) | .scheduled(id)
}
public enum ClockBackendUpdate: Hashable, Sendable { case scheduled(AlarmID), alerting(AlarmID), removed(AlarmID) }
```

### 5.2 `NotificationScheduling` — rungs C and D

```swift
public protocol NotificationScheduling: Sendable {
    func authorization() async -> Authorization                         // notifications, timeSensitive, criticalAlerts fields filled; others .unavailable
    func requestAuthorization(critical: Bool) async -> Authorization
    func add(_ requests: [NotificationRequestSpec]) async throws         // spec = identifier, fireDate, sound (digest or system), critical, title, body, thread, userInfo
    func remove(identifiers: [String])                                   // synchronous dispatch; pending and delivered
    func pendingIdentifiers() async -> [String]
    func deliveredIdentifiers() async -> [(identifier: String, date: Date)]
    func registerCategories()                                            // ZTRON_ALARM with STOP (background) action
}
public struct NotificationRequestSpec: Hashable, Sendable { … }           // data snapshot, built by the Materializer
```

### 5.3 `ActivityPresenting` — Live Activities (16.2+, no-op conformer below)

```swift
public protocol ActivityPresenting: Sendable {
    func enabled() async -> Authorization.Status                         // .unavailable below 16.2 or without NSSupportsLiveActivities
    func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String   // activity id; throws .backend(.visibility…)
    func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async
    func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async   // nil = .immediate
    func activeIDs() async -> [String]
}
public enum ActivityPhaseSnapshot: Hashable, Sendable, Codable {         // the phases the engine produces; §8.1 ActivityPhase adds `.paused`, which only AlarmKit produces
    case counting(start: Date, fire: Date), ringing(since: Date), finished(at: Date)
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)
}
```

### 5.4 `AlarmRinger` — rung E

```swift
public protocol AlarmRinger: Sendable {
    func ring(_ asset: SoundAsset, loop: Bool, ducking: Bool) async throws   // starts playback; returns when playback has started
    func stop() async                                                        // ≤ 20 ms to silence (T-PRF-2)
    var isRinging: Bool { get async }
    func keepAlive(_ on: Bool) async                                         // silent loop for the opt-in mode (§7.4); no-op when the host lacks the audio background mode
}
```

### 5.5 `AudibilityProbing`

```swift
public protocol AudibilityProbing: Sendable {
    func probe() async -> Audibility                                         // never throws; .unknown is a valid answer
    func focusAuthorization() async -> Authorization.Status
    func requestFocusAuthorization() async -> Authorization.Status
}
```

### 5.6 `TimeSource`

```swift
public protocol TimeSource: Sendable {
    var now: Date { get }
    func sleep(until date: Date) async throws                                // throws CancellationError only
}
```

### 5.7 `AlarmServices` — composition

```swift
public protocol AlarmServices: Sendable {
    associatedtype Clock: ClockBackend
    associatedtype Notifications: NotificationScheduling
    associatedtype Activities: ActivityPresenting
    associatedtype Ringer: AlarmRinger
    associatedtype Probe: AudibilityProbing
    associatedtype Time: TimeSource
    var clock: Clock { get }; var notifications: Notifications { get }; var activities: Activities { get }
    var ringer: Ringer { get }; var probe: Probe { get }; var time: Time { get }
    var storageURL: URL { get }                                              // the app container root (sounds, registry); tests pass a temporary directory
    var appGroupURL: URL? { get }                                            // App Group container (artwork) or nil
    var manifest: HostManifest { get }                                       // §4.2; the app module builds it once from Bundle.main
}
```

---

## 6. The engine and `AlarmCenter`

### 6.1 `Engine<Services: AlarmServices>` (`package actor`, Core)

- Holds the registry, the slot budget, the ladder, the scheduler task, the event bus and the current `Audibility`. All mutation happens inside the actor; every public value crossing out is `Sendable`.
- **Scheduler.** One task: `while true { let next = soonestInProcessFire(); try await time.sleep(until: next ?? .distantFuture); fire(next) }`, re-armed (cancel + restart) on every registry mutation. In-process fire at date `d`: if `now − d ≤ ringing timeout` (or ≤ 30 s for chimes) → emit `.fired`, start rung E (`ring(asset, loop: untilStopped, ducking: untilStopped)`), update the Live Activity to `.ringing`, emit `.ringing`; else the system already rang → emit `.fired` only. A ring ends on `stop`/`cancel` (host or user), on `timeout` (`.stopped(.timeout)`), or at the next occurrence − 1 s (`.stopped(.nextOccurrence)`).
- **Stop vs cancel.** `stop(id)`: silence the ring, cancel the remaining burst, `clock.stop`, end/update the Live Activity; a periodic or weekly alarm keeps its future occurrences, a one-shot completes. `cancel(id)`: everything `stop` does plus removal of every future occurrence, `clock.cancel`, `.cancelled`, registry removal, budget re-plan. Both are **non-async** on `AlarmCenter`: they enqueue on the actor and return; the system calls are issued within 50 ms (T-PRF-1) and the ringer is silent within 20 ms (T-PRF-2).
- **Background time.** Any work started while the scene is not active runs inside `ProcessInfo.processInfo.performExpiringActivity(withReason:)`; when `expired` is set the engine persists and stops without awaiting the system.
- **Events.** `AsyncStream` per subscriber, `.bufferingNewest(64)`; the per-alarm stream finishes after `.cancelled` or `.completed`.
- **Intent mailbox.** At `activate()` the engine observes `IntentMailbox.stopRequest` on Foundation's `NotificationCenter.default` (`userInfo["ztron.id"]`), performs `stop(id)` and posts `IntentMailbox.stopHandled` with the same id. This is how `StopAlarmIntent` (§8.5), which lives in a module that cannot depend on the app module, reaches the engine inside the app process without a global hook or an existential.
- `SystemEngine.shared` (app module) is the single `Engine<SystemServices>` (§2.1 exception). Core tests build `Engine<FakeServices>` directly.

### 6.2 `AlarmCenter` — the public value (app module, frozen surface)

```swift
public struct AlarmCenter: Sendable {
    public static var system: AlarmCenter { get }                        // fronts SystemEngine.shared
    // modes (copies; apply to alarms scheduled through the copy)
    public func keepingAliveInBackground() -> AlarmCenter               // rung E keep-alive (§7.4); needs UIBackgroundModes audio in the host
    public func withCriticalAlerts() -> AlarmCenter                     // the host holds Apple's Critical Alerts entitlement: requestAuthorization() asks for it, rung C becomes eligible (D-1)
    public func forwardingNotifications() -> AlarmCenter                // activate() leaves UNUserNotificationCenter.delegate alone; the host forwards (§7.1)
    // lifecycle
    public func activate()                                               // idempotent; call from App.init (R-08); never prompts
    public func reconcile()                                              // §4.6 on demand (hosts without the SwiftUI modifiers)
    // scheduling
    public func schedule(_ alarm: Alarm) async throws -> AlarmTicket
    public func cancel(_ id: AlarmID)
    public func cancelAll()
    public func stop(_ id: AlarmID)
    public func ticket(_ id: AlarmID) async -> AlarmTicket?
    public var tickets: [AlarmTicket] { get async }
    // observation
    public func events(of id: AlarmID) -> AsyncStream<AlarmEvent>
    public var events: AsyncStream<(id: AlarmID, event: AlarmEvent)> { get }
    public var audibility: AsyncStream<Audibility> { get }
    public func probeAudibility() async -> Audibility
    // permissions and host plumbing
    public func requestAuthorization() async -> Authorization            // notifications (+ critical when entitled), AlarmKit (26+, when the usage key exists), Focus (when entitled)
    public var authorization: Authorization { get async }
    public func storeArtwork(_ image: CGImage, named name: String) throws   // App Group `Artwork/<name>.png`, longest side capped at 512 px; throws .backend when no app group is declared
    public func handle(_ url: URL) -> Bool                               // "<scheme>://ztron-alarm/stop/<id>" (§8.5)
    public func handle(_ response: UNNotificationResponse) -> Bool       // for forwarding hosts; true when the notification was ours
    public func presentationOptions(for notification: UNNotification) -> UNNotificationPresentationOptions?   // nil when not ours
}
```

`schedule` before `activate()` throws `.notActivated`. `schedule` of an id already scheduled replaces it (§4.1). `cancel`/`stop`/`cancelAll` are idempotent and never throw.

### 6.3 Authorization flow

`requestAuthorization()`, in order: (1) `UNUserNotificationCenter.requestAuthorization([.alert, .sound])`, plus `.criticalAlert` only in `withCriticalAlerts()` mode (the host declares the entitlement; the package never guesses it — requesting the option without the entitlement is undefined platform behaviour); `criticalAlerts` is then read from `criticalAlertSetting` (`.enabled` ⇒ `.authorized`, `.disabled` ⇒ `.denied`, `.notSupported` or mode off ⇒ `.unavailable`); (2) on 26+ and when `manifest.hasAlarmKitUsageDescription`, `AlarmManager.shared.requestAuthorization()`; (3) when `manifest.hasFocusUsageDescription`, `INFocusStatusCenter.default.requestAuthorization`. It returns the resulting `Authorization`. `authorization` reads the same without prompting. `timeSensitive` is read from `timeSensitiveSetting` (`.notSupported` ⇒ `.unavailable` ⇒ the host lacks the capability).

### 6.4 Audio while alive (rung E rules)

- When a notification of ours arrives while the app is foreground, `presentationOptions` returns `[.banner, .list]` (no `.sound`) and rung E plays the full track; when the app is background-alive (keep-alive), the system plays the notification sound **and** rung E plays — frozen: rung E then suppresses itself for chime-grade alarms (one sound) and rings for alarm-grade alarms (the loop is what the Clock app does; the extra notification sound is accepted).
- `AVAudioSession`: category `.playback`, mode `.default`; options `[.duckOthers]` for alarm-grade, `[.mixWithOthers]` for chimes; activated right before playback, deactivated with `.notifyOthersOnDeactivation` after the ring; interruption `.began` pauses, `.ended` with `.shouldResume` resumes. `.playback` is why in-process rings survive Silent Mode (F-16).
- **Keep-alive** (`keepingAliveInBackground()` mode, off by default): when the scene leaves `.active` and an alarm scheduled through this mode has its next fire within **2 h**, the ringer plays a silent 1 s loop (`ztron-probe-silent.caf`, volume 0, `.mixWithOthers`) until the fire, a cancel, or the scene becomes active; the host MUST declare `UIBackgroundModes: audio` (`manifest.hasAudioBackgroundMode`), else the mode is a silent no-op and no event is emitted, because keep-alive never changes a `Delivery` guarantee (it only makes rung E likelier to be alive). README states the App Review risk (guideline 2.5.4). Keep-alive does not survive termination.

---

## 7. System services (`ZTronLiveActivities`)

### 7.1 Notification rung (C, D) — `Rungs/NotificationRung.swift`, `Rungs/NotificationDelegate.swift`

- Category `ZTRON_ALARM` with action `ZTRON_STOP` ("Stop", options `[]` → background launch, F-12) and `customDismissAction`; dismissing the banner (`UNNotificationDismissActionIdentifier`) also stops the burst.
- Request content: `title`, `body = subtitle`, `threadIdentifier = "ztron.<id>"`, `userInfo = ["ztron.id": id, "ztron.occurrence": n, "ztron.burst": k]`, `interruptionLevel = .timeSensitive` (D) or `.critical` with `criticalSoundNamed(…, withAudioVolume: 1.0)` (C; both the level and the sound require the entitlement, F-9/F-10). Triggers: `UNCalendarNotificationTrigger(dateMatching: year…second, repeats: false)` for one-shots and burst elements (exact dates), `(weekday, hour, minute, repeats: true)` for `.clock` weekly, `UNTimeIntervalNotificationTrigger(repeats: true)` for unbounded periodic ≥ 60 s (D-6).
- The delegate object (`NSObject, UNUserNotificationCenterDelegate`) is installed by `activate()` unless `forwardingNotifications()`; it answers `willPresent` through `presentationOptions(for:)` and `didReceive` through `handle(_:)` and ignores notifications that are not ours (returns `nil`/`false`, so a forwarding host can fall through to its own handling). `activate()` MUST run before the app finishes launching for a cold start from a notification to reach the delegate: Appendix D puts it in `App.init`.
- `remove(identifiers:)` calls `removePendingNotificationRequests` and `removeDeliveredNotifications` without awaiting.

### 7.2 AlarmKit rung (A, iOS 26+) — `Rungs/AlarmKitRung.swift`

- Mapping: `.countdown(s)` → `AlarmConfiguration(countdownDuration: .init(preAlert: s, postAlert: nil), schedule: nil, …)`; `.fixed(d)` → `schedule: .fixed(d)`; `.clock(h, m, days)` → `.relative(.init(time: .init(hour: h, minute: m), repeats: days.isEmpty ? .never : .weekly(days.map(Locale.Weekday.init))))`. `attributes = AlarmAttributes(presentation: AlarmPresentation(alert: .init(title: title, stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")), countdown: .init(title: title), paused: nil), metadata: ZTronAlarmMetadata(id, title, subtitle, artworkName), tintColor: .orange)`; `stopIntent: StopAlarmIntent(alarmID:)`, `secondaryIntent: nil`; `sound` per §4.4 A1/A2/default. `schedule(id: id.alarmKitUUID, configuration:)`.
- `updates`: `alarmUpdates` diffed against the registry's `alarmKitID`s → `.alerting` when `state == .alerting`, `.removed` when an id disappears.
- `maximumLimitReached` → the ladder retries on C/D (D-5) and emits `.degraded`.
- **G6 sound probe** (Appendix E-2): schedule a 15 s countdown with `.named("ztron-<digest>.caf")` placed in `Library/Sounds`, lock the simulator/device, observe whether the custom sound plays; result recorded in Appendix C as `A1 = yes/no`; the rung reads the recorded constant `AlarmKitRung.librarySoundsHonoured` (frozen default `false` until the probe says otherwise).
- The engine does **not** request an ActivityKit activity on rung A (D-9); the system drives `ZTronAlarmKitActivity`.

### 7.3 ActivityKit presenter (16.2+) — `Presenter/ActivityKitPresenter.swift`

`Activity<TimerActivityAttributes>.request(attributes:content:pushType: nil)` with `ActivityContent(state:, staleDate:, relevanceScore: 1)`; `update(_:)`; `end(_:dismissalPolicy:)`. Below 16.2 the conformer reports `.unavailable` and every call is a no-op (gate tested both ways, §8.7). `enabled()` reads `ActivityAuthorizationInfo().areActivitiesEnabled` and `manifest.supportsLiveActivities`.

### 7.4 Audio ringer (E) — `Ringer/*`

`AVAudioPlayer` over `SoundAsset.playbackURL` (or the bundled chime), `numberOfLoops = loop ? -1 : 0`, `prepareToPlay()` at schedule time for the soonest alarm (so `ring` starts within 50 ms); `AudioSessionLease` owns activation/deactivation and the interruption observer (`NotificationCenter` + `AVAudioSession.interruptionNotification`); `KeepAlive` implements §6.4. All on a dedicated serial executor; `stop()` calls `player.stop()` first, then deactivates.

### 7.5 Audibility probes — `Probes/*`

- **Silent Mode** (`SilentModeProbe`): `AudioServicesCreateSystemSoundID` on `ztron-probe-silent.caf` (0.5 s of silence), `AudioServicesPlaySystemSoundWithCompletion`, measure wall time to completion with `DispatchTime`: ≤ 100 ms ⇒ `.on`; ≥ 350 ms ⇒ `.off`; otherwise `.unknown`. Preconditions, else `.unknown` without playing: not on the simulator (`ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == nil`), the ringer is idle, no other audio session of ours is active. iPhones without a hardware switch expose the same Silent Mode through the Action Button; the probe is the same. Thresholds are the Appendix E-1 device measurement; if the measurement shows overlap, the probe returns `.unknown` and Appendix C records it (the callback contract is unchanged: `.unknown` is a valid answer the host must handle).
- **Focus** (`FocusProbe`): `INFocusStatusCenter.default.authorizationStatus`; `.authorized` → `focusStatus.isFocused` (`true` → `.active`, `false` → `.inactive`, `nil` → `.unknown`); otherwise `.notAuthorized`.
- **When probed:** at `activate()`, at every scene activation observed by any §9 modifier (or `reconcile()`), after every `schedule` (so `.scheduled(delivery)` is followed by an `audibility` emission), and on `probeAudibility()`. The stream emits only when the value changes or on demand.

### 7.6 Private clock rung (B, iOS ≤ 16.4, opt-in) — `Rungs/PrivateClockRung.swift`

- Compiled only under `ZTRON_PRIVATE_ALARMS` (§3.1). Pure dynamic lookup: `dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_NOW)`, `NSClassFromString`, `NSSelectorFromString`, `@convention(c)` casts of `class_getMethodImplementation`. No link-time symbol, no header.
- **Eligibility** (all required, evaluated once per process at `activate()`): `ProcessInfo.processInfo.operatingSystemVersion ≤ 16.4` (**frozen: the author's constraint, not a platform fact**), the framework loads, the classes `MTAlarmManager` and `MTMutableAlarm` resolve, and the **probe** (Appendix E-3) succeeds: add a disabled alarm titled `ztron-probe`, read it back through the manager, remove it, all within 2 s. Any failure ⇒ `rung == nil`, the ladder skips B, `Documentation/probes.md` records the failure reason. Without the private entitlement (F-19) the probe is expected to fail on a stock device; the rung is for sideloaded builds that carry the entitlement.
- **Semantics when eligible:** one-shot and weekly alarms become Clock alarms at **minute precision** (`Delivery.precision = .minutes(1)`, fire date rounded to the nearest minute); sound is a system tone (`customSoundInBackground = false`); `cancel`/`stop` call `removeAlarm:`/`dismissAlarm:`; `updates` polls nothing — the registry marks the alarm fired when the scheduler observes the fire date pass while alive, and reconciliation marks it `.stopped(.user)` when the alarm no longer exists in the manager. Countdown alarms use the same path (a Clock alarm at the rounded fire minute); the single-timer API of pre-17 Clock is **not** used (frozen: out of v1).
- Expected selectors (unverified, for the probe to try in order): `+[MTAlarmManager alloc]`/`-init`, `-[MTAlarmManager addAlarm:]` (with and without a completion block), `-alarms`/`-alarmsWithCompletion:`, `-removeAlarm:`, `-[MTMutableAlarm init]`, setters `hour`, `minute`, `title`, `enabled`, `repeatSchedule`. The probe records which resolved.

---

## 8. Live Activity layer (`ZTronLiveActivitiesActivity`, `ZTronLiveActivitiesWidget`)

### 8.1 Attributes, metadata, snapshot (frozen; T-ACT-2 asserts ≤ 4 KB)

```swift
@available(iOS 16.2, *)
public struct TimerActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable { public let phase: ActivityPhaseSnapshot }   // §5.3 type; Codable
    public let alarmID: AlarmID, title: String, subtitle: String, artworkName: String?, ringing: Ringing, schemeStopURL: URL?
}
@available(iOS 26.0, *)
public struct ZTronAlarmMetadata: AlarmMetadata { public let alarmID: AlarmID, title: String, subtitle: String, artworkName: String? }

public enum ActivityPhase: Hashable, Sendable {
    case counting(start: Date, fire: Date)
    case paused(remaining: Span)                 // AlarmKit only (v1 never shows a pause button; the case keeps the mapping total)
    case ringing(since: Date)
    case finished(at: Date)
    case waiting(next: Date, interval: Span, occurrence: Int, total: Int?)   // periodic
}
public struct ActivitySnapshot: Hashable, Sendable {
    public let alarmID: AlarmID, title: String, subtitle: String, artworkName: String?
    public let phase: ActivityPhase
    public let isStale: Bool
    public let stopURL: URL?                     // 16.x deep link; nil when the host declares no scheme
    public func artwork(maxPixels: Int = 512) -> CGImage?    // ImageIO from the App Group `Artwork/<name>.png`; nil when absent or no group
    @available(iOS 16.2, *) public init(attributes: TimerActivityAttributes, state: TimerActivityAttributes.ContentState, isStale: Bool)
    @available(iOS 26.0, *) public init(alarmAttributes: AlarmAttributes<ZTronAlarmMetadata>, state: AlarmPresentationState, isStale: Bool)   // countdown → .counting, paused → .paused, alert → .ringing(since: now)
}
// declared in ZTronLiveActivitiesWidget (Snapshotting.swift), the only module that imports WidgetKit:
@available(iOS 16.2, *) extension ActivitySnapshot { public init(_ context: ActivityViewContext<TimerActivityAttributes>) }
@available(iOS 26.0, *) extension ActivitySnapshot { public init(_ context: ActivityViewContext<AlarmAttributes<ZTronAlarmMetadata>>) }
```

### 8.2 `ActivityPresentation` — the host-facing boundary (no `AnyView`)

```swift
public protocol ActivityPresentation: Sendable {
    associatedtype LockScreen: View
    associatedtype ExpandedLeading: View, ExpandedTrailing: View, ExpandedCenter: View, ExpandedBottom: View
    associatedtype CompactLeading: View, CompactTrailing: View, Minimal: View
    @ViewBuilder func lockScreen(_ snapshot: ActivitySnapshot) -> LockScreen
    @ViewBuilder func expandedLeading(_ snapshot: ActivitySnapshot) -> ExpandedLeading
    @ViewBuilder func expandedTrailing(_ snapshot: ActivitySnapshot) -> ExpandedTrailing
    @ViewBuilder func expandedCenter(_ snapshot: ActivitySnapshot) -> ExpandedCenter
    @ViewBuilder func expandedBottom(_ snapshot: ActivitySnapshot) -> ExpandedBottom
    @ViewBuilder func compactLeading(_ snapshot: ActivitySnapshot) -> CompactLeading
    @ViewBuilder func compactTrailing(_ snapshot: ActivitySnapshot) -> CompactTrailing
    @ViewBuilder func minimal(_ snapshot: ActivitySnapshot) -> Minimal
    var keylineTint: Color? { get }              // default nil (extension)
}

public struct CountdownPresentation: ActivityPresentation {   // the default, "Apple Music" layout
    public init()
    public func accented(_ color: Color) -> CountdownPresentation      // default .orange
    public func hidingArtwork() -> CountdownPresentation
    public func hidingSubtitle() -> CountdownPresentation
}
```

`CountdownPresentation` lock screen: artwork (56 pt, rounded 12) · title + subtitle · `Text(timerInterval: start…fire, countsDown: true)` monospaced digits · `ProgressView(timerInterval:)` tinted · trailing **Stop** (`Button(intent:)` on 17+, `Link(destination: stopURL)` on 16.2–16.x when a scheme exists, nothing otherwise). `.ringing`: the countdown is replaced by "Time's up" with the accent background pulsing (no animation when `isStale`); `.finished`: dimmed "Done"; `.waiting`: "Next in" + countdown to `next` and "n of total". Dynamic Island: compact leading = artwork or `timer` symbol, compact trailing = countdown, minimal = ring progress (`ProgressView(timerInterval:)` circular), expanded = leading artwork, center title/countdown, trailing Stop, bottom progress. Accessibility labels: "Timer <title>, <remaining> remaining" / "Timer <title> finished".

### 8.3 Widgets and bundle wiring

```swift
@available(iOS 16.2, *)
public struct ZTronTimerActivity<Presentation: ActivityPresentation>: Widget {
    public init(_ presentation: Presentation)
    public var body: some WidgetConfiguration   // ActivityConfiguration(for: TimerActivityAttributes.self) { lockScreen } dynamicIsland: { Regions.island(presentation, snapshot) }
}
@available(iOS 26.0, *)
public struct ZTronAlarmKitActivity<Presentation: ActivityPresentation>: Widget {
    public init(_ presentation: Presentation)
    public var body: some WidgetConfiguration   // ActivityConfiguration(for: AlarmAttributes<ZTronAlarmMetadata>.self) …
}
```

Host extension (Appendix D): `struct HostWidgets: WidgetBundle { var body: some Widget { ZTronTimerActivity(CountdownPresentation()); if #available(iOS 26, *) { ZTronAlarmKitActivity(CountdownPresentation()) } } }` (legal since 16.1, F-8). A custom presentation is a struct conforming to §8.2; its views are typed through the generic parameter, never erased (R-10).

### 8.4 Dynamic Island

`Regions.island(_:_:)` builds `DynamicIsland(expanded: { DynamicIslandExpandedRegion(.leading) {…}; .trailing; .center; .bottom }, compactLeading:, compactTrailing:, minimal:)` from the presentation, applies `.keylineTint(presentation.keylineTint)` and `.widgetURL(snapshot.stopURL)` (16.x deep link; on 17+ the Stop button is the affordance and the URL opens the app). **Frozen: no hardware probing.** On devices without a Dynamic Island the system shows only the Lock Screen view; the package behaves identically and the non-island simulator leg (iPhone SE 3rd generation) is where that is tested (R-09). An `EmptyView` region is a legal "absent" region.

### 8.5 Intents and deep links

- `StopAlarmIntent: LiveActivityIntent` (17+): `@Parameter var alarmID: String`; `openAppWhenRun = false`. It runs in the app process (F-7 ◊), where `App.init` has already run `activate()`, so `perform()` posts `IntentMailbox.stopRequest` on `NotificationCenter.default`, awaits the matching `stopHandled` through `NotificationCenter.default.notifications(named:)` with a 2 s timeout, and returns `.result()` either way (the timeout only means the host forgot `activate()`; the system has already silenced a rung-A alert, and rung C/D bursts are cancelled at the next reconciliation). The module split (§3.1) forbids a direct call into `AlarmCenter`; the mailbox is the in-process seam (§6.1). The same type is the AlarmKit `stopIntent` (F-3), so a rung-A stop also flows through the engine (`.stopped(.user)`).
- `ZTronLiveActivitiesIntents: AppIntentsPackage` lists the intent; the host adds it to its own `AppIntentsPackage.includedPackages` (Appendix D).
- 16.2–16.x: `Link`/`widgetURL` to `<scheme>://ztron-alarm/stop/<id>`; the host's `.onOpenURL { _ = AlarmCenter.system.handle($0) }` stops the alarm. Without `ZTronLiveActivitiesURLScheme` the activity carries no stop affordance and tapping opens the app.

### 8.6 Staleness, window, ending (frozen)

- `staleDate = fireDate` for `.counting`, `= next` for `.waiting`, `nil` for `.ringing`/`.finished`. The lock-screen view renders `isStale && phase is .counting` as `.ringing` ("Time's up") — best effort (F-5 ◊ forum reports of stale re-render not always happening): the notification is the primary dead-app signal; this is the secondary one.
- Request only when foreground and `fire − now ≤ 8 h` (D-9); longer horizons are requested at the first reconciliation inside the window. `.clock` weekly alarms therefore show an activity only if the app comes to the foreground within 8 h of the next fire (documented limitation).
- End: `stop`/`cancel` by host or user → `end(nil, .immediate)`; `.stopped(.timeout)` or `.completed` without user action → `end(finished, dismissAfter: fire + 15 min)`; periodic alarms update `.waiting` after each in-process fire and end `.immediate` on completion. Orphan activities (no registry entry) are ended at reconciliation.

### 8.7 Availability gates (every gate: both branches tested, T-AVL-1)

| Feature | ≥ | Fallback |
|---|---|---|
| Live Activities (`ActivityKitPresenter`, `ZTronTimerActivity`, `isStale`) | iOS 16.2 | presenter reports `.unavailable`; no activity; `.liveActivity(.unavailable(reason:))` |
| `Button(intent:)` Stop / `LiveActivityIntent` | iOS 17.0 | `Link`/`widgetURL` deep link when a scheme exists, else no affordance |
| AlarmKit rung and `ZTronAlarmKitActivity` | iOS 26.0 | ladder continues at B/C/D/E |
| Private clock rung | iOS ≤ 16.4 ∧ build flag ∧ probe | ladder continues at C/D/E |
| `UNNotificationInterruptionLevel.timeSensitive`, `INFocusStatusCenter`, `Text(timerInterval:)` inside the extension | iOS 15 / 16 (extension floor) | — |

---

## 9. SwiftUI API (`ZTronLiveActivities`)

### 9.1 Environment and modifiers (frozen; `some View` as SwiftUI's own modifiers)

```swift
extension EnvironmentValues { public var alarmCenter: AlarmCenter { get set } }   // default .system
extension View {
    public func alarmCenter(_ center: AlarmCenter) -> some View
    public func alarm(_ alarm: Alarm, isActive: Binding<Bool>) -> some View
    public func onAlarmEvent(_ id: AlarmID, perform action: @escaping @MainActor (AlarmEvent) -> Void) -> some View
    public func onAlarmEvents(perform action: @escaping @MainActor (AlarmID, AlarmEvent) -> Void) -> some View
    public func onAudibilityChange(perform action: @escaping @MainActor (Audibility) -> Void) -> some View
}
public struct AlarmCountdown: View {              // in-app remaining time of a scheduled alarm
    public init(_ id: AlarmID)
    public func showingHours() -> AlarmCountdown   // default: hours shown only when ≥ 1 h
}
```

### 9.2 Semantics

- `.alarm(_:isActive:)` keeps the binding and the registry in step: on appear, `isActive` is set to whether `id` is scheduled; `false → true` schedules (`schedule` runs in a `.task(id:)`; a failure sets the binding back to `false` and the engine emits `.failed(error)` on the id's stream, observable through `onAlarmEvent`); `true → false` cancels; a changed `Alarm` value while active re-schedules (replace, §4.1); `.cancelled`/`.completed` events set the binding to `false`. Disappearing does **not** cancel (alarms outlive views, R-07).
- `onAlarmEvent`/`onAlarmEvents` subscribe in `.task(id:)` to `events(of:)`/`events` and call `action` on the main actor; they also drive reconciliation and probing: every modifier of §9 observes `@Environment(\.scenePhase)` and calls `reconcile()` + a probe when the phase becomes `.active` (coalesced to one per activation across all modifiers, T-UI-3).
- `onAudibilityChange` fires on appear with the current value and on every change of `audibility`.
- `AlarmCountdown` renders `Text(timerInterval: now…fire, countsDown: true)` on 16+ and `Text(fire, style: .timer)` on 15 (§9.3), "Done" when `.finished`, "Ringing" when `.ringing`, and updates its dates from `events(of:)`. No `Timer`, no `TimelineView` polling (`TimelineView` is allowed but not needed).

### 9.3 Availability gates (T-AVL-1)

| Feature | ≥ | Fallback |
|---|---|---|
| `Text(timerInterval:countsDown:)` in `AlarmCountdown` | iOS 16 | `Text(_:style: .timer)` (15) |
| `.task(id:)`, `scenePhase`, `onOpenURL`, `AsyncStream` | iOS 15 | — |

---

## 10. Requirements → acceptance tests

| R | Requirement (terse) | Tests (family, phase) |
|---|---|---|
| R-01 | iOS 15.0 floor: every target compiles at 15; the demo runs on the min leg; every ActivityKit/AppIntents/AlarmKit use is behind `@available` | CI min-OS leg, T-AVL-1 (P7) |
| R-02 | Countdown timers: schedule, fire at `scheduledAt + span` (within 2 s on the simulator when delivered by the system, ±100 ms in-process), ring until stopped or timeout, Stop from app, notification action, Live Activity button/deep link | T-ENG-1 (P3 host, fakes), T-SYS-1 (P4 sim), T-ACT-4 (P5 sim) |
| R-03 | Clock alarms: next matching time incl. DST cases, weekly recurrence → calendar triggers / AlarmKit `.relative` | T-SCH-1 (P1), T-SYS-2 (P4), T-AK-2 (P6) |
| R-04 | Audio at expiry from mp3/wav/aiff/caf/m4a/PCM: decode, ≤ 29.5 s CAF with fade in `Library/Sounds`, full-length in-process loop, digest idempotence, unreadable → error | T-SND-1…4 (P2 host), T-SYS-3 (P4) |
| R-05 | Live Activity on the Lock Screen (16.2+): requested foreground within 8 h, phases `.counting → .ringing → .finished`, `.waiting` for periodic, ends per §8.6, deferred otherwise with event | T-ACT-1 (P5 sim), T-ENG-4 (P3) |
| R-06 | Periodic alarms: occurrences maths, bounded/unbounded, < 60 s rules, repeating trigger, look-ahead top-up at fire and reconciliation, never rung A/B | T-SCH-2 (P1), T-BUD-2 (P1), T-ENG-5 (P3) |
| R-07 | Survive background: in-process scheduler fires late-but-within-timeout; keep-alive mode plays the silent loop only with the background mode and only within 2 h; views disappearing never cancel | T-ENG-2 (P3), T-SYS-4 (P4), T-UI-2 (P7) |
| R-08 | Survive termination: registry restore at `activate()`, delivered-notification discovery emits one `.fired`, pending requests re-materialised, AlarmKit alarms matched by `alarmKitUUID`, orphan activities ended | T-ENG-6 (P3), T-SYS-5 (P4: kill + relaunch via `simctl terminate`), T-AK-3 (P6) |
| R-09 | Dynamic Island: all four expanded regions + compact + minimal assembled from the presentation; identical behaviour on a non-island device (lock-screen view only) | T-WDG-2 (P5, iPhone 16 and iPhone SE legs) |
| R-10 | Programmatic API complete and chain-only: no bag type, no `any` in public signatures, no `AnyView`; custom `ActivityPresentation` compiles from outside the package with generic views | T-API-1 (P1…P9), CI job 5 (demo's `MinimalPresentation`) |
| R-11 | SwiftUI modifiers: `.alarm(isActive:)` round trip, re-schedule on value change, events on main actor, audibility callback on appear + change, `AlarmCountdown` on 15 and 16+ | T-UI-1…4 (P7 sim) |
| R-12 | Silent Mode: rungs A/B/C report `breaksThroughSilentMode == true`, D `false`; in-process ring uses `.playback`; probe returns `.on/.off/.unknown` with thresholds from Appendix E-1; `.unknown` on the simulator; callback delivered through stream and modifier | T-LAD-1 (P3), T-PRB-1 (P7 device), T-SYS-6 (P4) |
| R-13 | Focus: D carries `.timeSensitive`; `breaksThroughFocus` true iff the capability is present; Focus probe states map per §7.5 | T-LAD-1, T-PRB-2 (P7 device) |
| R-14 | Kill quickly: `cancel`/`stop` return without awaiting; system removal issued ≤ 50 ms; ringer silent ≤ 20 ms; idempotent; works from a background notification action and from the intent | T-PRF-1/2 (P9), T-ENG-3 (P3), T-SYS-7 (P4) |
| R-15 | §2.1 bans hold in every target; default binaries contain no private-API strings | ban-grep (CI job 6), T-PRV-1 (CI job 8) |
| R-16 | Ladder: D-1…D-5 selection for every authorization matrix row; degradation events on revocation and `maximumLimitReached` | T-LAD-1…3 (P3) |
| R-17 | Slot budget: ≤ 56 own requests, shares per D-7, soonest-first, bursts shrink first, `budgetExhausted` only at zero | T-BUD-1…3 (P1 host, P4 sim count check) |
| R-18 | Authorization: `requestAuthorization` order, `.criticalAlert` only in `withCriticalAlerts()` mode, no prompt from any other call, capability detection via settings, `bestRung` | T-AUTH-1 (P3 fakes), T-SYS-8 (P4) |
| R-19 | Registry: versioned, atomic, incompatible major → empty + error event, round trip of every `ScheduledAlarm` field | T-REG-1 (P3) |
| R-20 | Live Activity payload ≤ 4 KB for maximal field lengths | T-ACT-2 (P5) |
| R-21 | Private rung: compiled only with the flag; eligible only ≤ 16.4 + probe; minute precision reported; failure ⇒ `rung == nil` and ladder continues | T-PRV-1…3 (P8; device leg optional) |
| R-22 | Every §8.7/§9.3 gate has both branches tested | T-AVL-1 (P7) |
| R-23 | Determinism: occurrences, budget, digests, `alarmKitUUID` bit-identical across runs and threads | T-DET-1 (P1…P3) |
| R-24 | Replacement semantics: re-scheduling an id cancels then schedules with exactly `.cancelled`, `.scheduled` | T-ENG-7 (P3) |
| R-25 | Host integration checklist (Appendix D) is sufficient: the demo app passes every simulator test with only those steps | CI job 5 |
| R-26 | §11 budgets hold in release | T-PRF-1…7 (P9) |
| R-27 | Default presentation accessibility labels and Dynamic Light/Dark rendering | T-WDG-3 (P5, ImageRenderer snapshots) |
| R-28 | Artwork: `storeArtwork` writes PNG ≤ 512 px to the App Group; the widget loads it; missing group ⇒ `nil` artwork and no crash | T-ACT-3 (P5) |

---

## 11. Performance budgets (asserted in P9 with release builds; host = this Mac, sim = iPhone 16 simulator; a budget may be loosened at most ×2 by an Appendix C note that cites the measurement)

| T | Scenario | Budget |
|---|---|---|
| T-PRF-1 | `cancel(id)` → `remove(identifiers:)` / `clock.cancel` issued (fake services record the time) | ≤ 50 ms after the call returns; the call itself ≤ 1 ms |
| T-PRF-2 | Ringer `stop()` → `AVAudioPlayer.isPlaying == false` (sim) | ≤ 20 ms |
| T-PRF-3 | `schedule` of a `.bundled` 30 s mp3, first time (decode + trim + write) (sim) | ≤ 1.5 s; cached ≤ 50 ms |
| T-PRF-4 | `PCMTrack` 30 s stereo render + write (host) | ≤ 300 ms |
| T-PRF-5 | Registry load/save with 100 alarms × 24 occurrences (host) | ≤ 20 ms each |
| T-PRF-6 | In-process fire latency (foreground, sim): `now − fireDate` at `.fired` | ≤ 100 ms |
| T-PRF-7 | Occurrence maths: 10 000 `.clock` next-date computations (host) | ≤ 200 ms |
| T-PRF-8 | Silent-mode probe wall time (device, Appendix E-1) | ≤ 700 ms |

Measurement: `ContinuousClock` around the call, median of 5 runs after 1 warm-up, `-c release` on the host; simulator numbers through the P4 test host with manual timing.

---

## 12. Concurrency, CI, enforcement

### 12.1 Concurrency model

- Core model and maths: pure value code, no isolation, every public type `Sendable`. `Engine` is a `package actor`; `AlarmCenter` is a `Sendable` struct whose methods hop into the actor (`cancel`/`stop` fire-and-forget through `Task { await engine… }` with `.userInitiated` priority). The ringer runs on its own serial executor; SwiftUI callbacks are `@MainActor`.
- Tests: swift-testing, parameterised; fakes for every §5 protocol in `Tests/…/Fakes/`; `FakeTimeSource` advances time deterministically (no sleeps); seeded property tests with `SplitMix64(seed: 0x5A17_0DD5)`.

### 12.2 CI jobs (`.github/workflows/ci.yml`; every job required)

1. **Host tests + coverage:** `swift test --enable-code-coverage -j 3` then `scripts/coverage-gate.sh`: `ZTronLiveActivitiesCore 100 100` (line, region).
2. **Min-OS simulator:** `xcodebuild test` on the oldest installed iOS runtime (locally **18.2**, devices **iPhone 16** and **iPhone SE (3rd generation)** — the second is the no-Dynamic-Island leg; CI adds a 15.x leg when a runner has it — required when present, documented when absent). Coverage gates: `ZTronLiveActivitiesActivity 97.5 90`, `ZTronLiveActivitiesWidget 90 80 --total`, `ZTronLiveActivities 90 80 --total` (exclusions listed in `coverage-exclusions.md`: SwiftUI bodies, the AlarmKit rung on legs < 26, the private rung).
3. **Latest simulator:** newest installed runtime (locally **26.4**, iPhone 17): adds T-AK-* (rung A, authorization prompt accepted through the test host's UI automation).
4. **Newest 6.x toolchain:** host build + tests, zero warnings (`-warnings-as-errors` in CI only).
5. **External-conformer build:** `Examples/DemoApp` builds (app + widget extension; contains `MinimalPresentation: ActivityPresentation`).
6. **Ban grep:** `scripts/bans.sh` (§2.1 names over `Sources/`, `Tests/`, `Examples/`).
7. **API surface:** `scripts/api-surface.sh` diffs interface dumps of the four modules against `Documentation/API/*.txt` committed at P9.
8. **Binary strings:** `scripts/binary-strings.sh` builds the default products for the simulator and fails if `MobileTimer`, `MTAlarm` or `mobiletimerd` occur (T-PRV-1); builds once more with `ZTRON_PRIVATE_ALARMS=1` and asserts they do occur.
9. **TSan leg** on the host tests.

Device legs (silent-mode thresholds, Focus, AlarmKit through Silent Mode, private rung) are **manual**, run at G6/G7/G8 on the author's devices, with results recorded in `Documentation/probes.md` and Appendix C.

### 12.3 Local gates

`swift test --filter ZTronLiveActivitiesCoreTests` is the cheap loop (seconds). Simulator only at gates G4–G10. `swift build -j 3` at most (8 GB host).

---

## 13. Phase plan and execution protocol

### 13.1 Protocol (binding for a build run)

1. **Phase-serial.** Execute the rows below in order; one todo list per phase derived from its row; finish the gate, commit `P<n>: G<n> green`, move on. No cross-phase refactors unless a failing test names the earlier phase.
2. **Host first, simulator late.** Core is host-tested; the simulator is used from G4.
3. **Thinking budget.** Extended reasoning only on rows marked ⚡. Everything else is mechanical execution of this spec.
4. **No exploration, no new abstractions.** §3.2 tree and §4–§9 API are frozen. YAGNI is policy.
5. **Edit, don't rewrite.** Files < 300 lines, split per §3.2.
6. **Deterministic tests only.** Fakes for time and services; no sleeps.
7. **Gate failure = fix forward.** Three consecutive failed attempts at one gate → take the phase's frozen degradation rung if one exists (G6 sound probe → A2/default; G8 private probe → rung unavailable), record it in Appendix C, continue; with no rung, write `BLOCKERS.md` (minimal repro) and stop the phase.
8. **Tooling installs:** exactly one allowed, `xcodegen` (P4 test host, P10 demo). No SPM dependencies, ever.
9. **Output economy:** commits and the todo list are the log; no progress essays.
10. **Amendments:** anything the toolchain or a probe forces is an Appendix C row: number, date, section touched, the forcing fact, the replacement. §2–§12 are never edited.

### 13.2 Phases

| P | ⚡ | Scope (files per §3.2) | Exit gate |
|---|---|---|---|
| **P0** | – | `Package.swift` (tools 6.0, `.iOS(.v15)`/`.macOS(.v12)`, 4 products, env-gated `ZTRON_PRIVATE_ALARMS` define, resources), `CLAUDE.md` (Appendix A verbatim), `scripts/bans.sh`, `scripts/coverage-gate.sh`, `scripts/binary-strings.sh`, `ci.yml` skeleton; every public type of §4–§9 declared as a compiling stub. | **G0:** `swift build` clean on host; ban-grep green. |
| **P1** | – | Core model: `AlarmID` (+ `alarmKitUUID`), `Span`, `Weekday`, `Schedule`, `Bound`, `Alarm` chain (I-1…I-3), `AlarmSound`, `PCMTrack`, `Delivery`/`Audibility`/`Authorization`, events, ticket, errors, `ScheduledAlarm`; `Occurrences` (§4.3 incl. DST fixtures), `SlotBudget` (D-7). Tests T-SCH-1/2, T-BUD-1/2, T-API-1 (first digest), T-DET-1: every verb, totality, 10 000 seeded chains, occurrence oracle vs brute force, budget shares and ordering, determinism. | **G1:** Core tests green; **Core 100/100**. |
| **P2** | – | Sound pipeline: decode (fixtures: 3 s mp3, 45 s wav, 10 s aiff, 2 s caf, 5 s m4a), PCM render, trim + fade, CAF write, digests, `SoundStore` GC. Tests T-SND-1…4 (read back with `AVAudioFile`, assert frame counts and fade). | **G2:** green; Core 100/100. |
| **P3** | ⚡ | Engine with fakes: `Ladder` (D-1…D-5 over the full authorization matrix), `Materializer` (bursts, calendar/interval triggers, periodic look-ahead, replacement), `Scheduler` (fire, late fire, timeout, next-occurrence stop), `Registry` (+ incompatible version), `Reconciler` (delivered discovery, orphans, top-ups, idempotence), `EventBus`, Live Activity requests/deferrals/ends. Tests T-ENG-1…7, T-LAD-1…3, T-AUTH-1, T-REG-1, T-DET-1. | **G3:** green; **Core 100/100**. |
| **P4** | ⚡ | App module: `SystemServices`, `NotificationRung` + delegate + categories, `AudioRinger` + `AudioSessionLease` + `KeepAlive`, `SystemTimeSource`, `SystemClockBackend` (none/AlarmKit dispatch; AlarmKit rung stub returning `nil` below 26), `AlarmCenter` (all methods), `SystemEngine`. `xcodegen` test host. Sim tests T-SYS-1…8 (real `UNUserNotificationCenter` on 18.2: schedule, fire, delivered discovery after `simctl terminate` + relaunch, background action Stop, presentation options, budget count, ringer timing). | **G4:** sim suite green on iPhone 16 (18.2). |
| **P5** | ⚡ | Activity + Widget modules: attributes, metadata, `ActivitySnapshot` (both inits), `ArtworkStore`, `StopAlarmIntent` + package, `ActivityPresentation`, `CountdownPresentation`, `Regions`, both widgets, `ActivityKitPresenter`, deep link handling. Tests T-ACT-1…4, T-WDG-1…3 (ImageRenderer snapshots light/dark, iPhone 16 + iPhone SE legs). | **G5:** green on both 18.2 devices; T-ACT-2 ≤ 4 KB. |
| **P6** | ⚡ | AlarmKit rung on the 26.4 leg: mapping, `alarmUpdates` diff, `maximumLimitReached` fallback, `ZTronAlarmKitActivity` snapshot mapping; **sound probe E-2** on simulator and device → Appendix C row (`A1`); device check: alarm rings through Silent Mode and a Focus. Tests T-AK-1…3. | **G6:** 26.4 suite green; probe result recorded. |
| **P7** | – | Probes (`SilentModeProbe`, `FocusProbe`), audibility stream, SwiftUI modifiers, `AlarmCountdown`, scene-phase reconciliation coalescing, availability gates. Tests T-UI-1…4, T-AVL-1, T-PRB-1/2 (device, thresholds E-1 → `Documentation/probes.md`). | **G7:** sim suites green on 18.2 and 26.4; probe thresholds recorded. |
| **P8** | ⚡ | Private rung under the flag: loader, class/selector resolution, probe E-3, `ClockBackend` conformance, minute rounding, eligibility gate; `binary-strings.sh` both ways. Device ≤ 16.4 if available; otherwise the rung is recorded `unavailable (no device)` in Appendix C and T-PRV-2/3 run against a fake runtime. Time-boxed: three attempts (protocol rule 7). | **G8:** CI job 8 green both ways; T-PRV-1…3 green. |
| **P9** | – | Budgets T-PRF-1…8 asserted (release); coverage gates locked (§12.2) incl. `coverage-exclusions.md`; API digests committed; `scripts/api-surface.sh`. | **G9:** CI jobs 1–9 all green. |
| **P10** | – | DocC 100 %, README (one-page interface: chain, center, modifiers, widget wiring, Appendix D checklist, review-risk notes for keep-alive and the private rung), `Examples/DemoApp` (timer, clock alarm, interval trainer; widget extension with `CountdownPresentation` and `MinimalPresentation`; artwork), §14 checklist. | **G10:** CI fully green; §14 all ✓. |

---

## 14. Definition of Done

- [x] Every row of §10 has green tests on host and on the 18.2 (both devices) and 26.4 simulator legs; device-only rows are recorded in `Documentation/probes.md`; every §11 budget asserts. (Verified 2026-12-14, Appendix C-30; the device rows' results wait for the author's devices.)
- [x] Coverage gates per §12.2 pass; ban-grep and binary-strings pass. (Verified 2026-12-14, Appendix C-30.)
- [x] API digests match §4.2, §5, §6.2, §8.1–§8.3, §9 exactly (no extra public symbols). (Verified 2026-12-14, job 7, Appendix C-29 / C-30.)
- [x] `Examples/DemoApp` builds and runs on the min leg and the latest runtime with only the Appendix D steps; `MinimalPresentation` conforms from outside the package. (Verified 2026-12-14, job 5, Appendix C-30.)
- [x] Appendix C lists every deviation and every probe result (`A1`, silent thresholds, private rung) with its forcing fact. (Verified 2026-12-14: A1 and the silent thresholds wait for the author's device, C-19 / C-23; the private rung is recorded unavailable, C-28.)
- [ ] Zero warnings on the 6.0 and newest 6.x toolchains; TSan leg clean. (Newest 6.x — Swift 6.3.1 — with zero warnings and the TSan leg clean, verified 2026-12-14; the 6.0 toolchain needs CI job `toolchain-6-0` on a runner with Xcode 16: `BLOCKERS.md`, Appendix C-30.)
- [x] Every public declaration has a DocC comment; README shows the one-page interface and the delivery ladder table with its guarantees. (Verified 2026-12-14, job 7's DocC check, Appendix C-30.)

---

## Appendix A — `CLAUDE.md` (create verbatim at P0)

```
# ZTronLiveActivities
Spec: SPEC.md is the single source of truth. Read §1–§6 + the active phase row (§13.2) and the sections that row names.
Never fetch the web: platform facts are in §2.3. API (§4.2, §5, §6.2, §8, §9) and tree (§3.2) are frozen; deviations and probe results go to Appendix C only.
Cheap loop: swift test --filter ZTronLiveActivitiesCoreTests. Simulator from G4 (iPhone 16 + iPhone SE 3rd gen on 18.2, iPhone 17 on 26.4). -j 3 max.
Bans (CI grep): UIKit, Combine, AnyView, ObservableObject, @Observable, @Published, @StateObject, @ObservedObject, @EnvironmentObject,
UIApplication/UIScreen/UIDevice/UIWindow, fatalError, try!, as!, @_exported, the Timer API / asyncAfter / Task.sleep outside
Probes/SystemTimeSource.swift, private API text outside Rungs/PrivateClockRung.swift (#if ZTRON_PRIVATE_ALARMS) — in Sources/, Tests/, Examples/.
schedule/cancel/stop/activate never prompt. Only requestAuthorization() prompts.
Commit per green gate: "P<n>: G<n> green". Three failed gate attempts → take the frozen rung (G6 sound A2/default, G8 rung unavailable) or write BLOCKERS.md and stop the phase.
```

## Appendix B — Command reference

```bash
swift build -j 3
swift test --filter ZTronLiveActivitiesCoreTests
swift test --enable-code-coverage -j 3 && scripts/coverage-gate.sh ZTronLiveActivitiesCore 100 100
scripts/coverage-gate.sh ZTronLiveActivitiesActivity 97.5 90
scripts/coverage-gate.sh ZTronLiveActivitiesWidget 90 80 --total
scripts/coverage-gate.sh ZTronLiveActivities 90 80 --total
scripts/bans.sh
scripts/binary-strings.sh                    # CI job 8, both build modes
scripts/api-surface.sh                       # P9+: diff interface dumps against Documentation/API
xcodebuild test -scheme ZTronLiveActivities-Package -destination 'platform=iOS Simulator,name=iPhone 16'                 # min leg (18.2), Dynamic Island
xcodebuild test -scheme ZTronLiveActivities-Package -destination 'platform=iOS Simulator,name=iPhone SE (3rd generation)' # min leg (18.2), no Dynamic Island
xcodebuild test -scheme ZTronLiveActivities-Package -destination 'platform=iOS Simulator,name=iPhone 17'                 # latest leg (26.4), AlarmKit
ZTRON_PRIVATE_ALARMS=1 swift build -j 3      # private rung compiled in (P8)
swift test -c release --filter Performance   # §11 budgets
xcrun simctl terminate booted <bundle-id>    # T-SYS-5 termination leg
```

`scripts/bans.sh` and `scripts/coverage-gate.sh` follow the ZTronPopoverKit scripts of the same names (grep over the listed directories; llvm-cov export with region coverage standing in for branch coverage), with this package's target names and directories.

## Appendix C — Amendments and probe results (agent-recorded; empty at v1.0)

| # | Date | Section | Forcing fact | Replacement |
|---|---|---|---|---|
| C-1 | 2026-12-12 | §2.2, §3.1 | `ActivityKit`, `AlarmKit` and `AVAudioSession` do not exist in the macOS SDK, so the three iOS-only modules cannot compile for the `.macOS(.v12)` host platform that the Core test loop needs. | Every source file of `ZTronLiveActivitiesActivity`, `ZTronLiveActivitiesWidget` and `ZTronLiveActivities` (and their test targets) is wrapped in `#if os(iOS) … #endif`; on macOS those modules compile to empty modules. §2.2's "one code path per gate" is about `@available` gates and is unchanged. |
| C-2 | 2026-12-12 | §8.2, §8.3 | SwiftUI's `Widget` protocol requires `init()`; a generic `ZTronTimerActivity<Presentation>` can only satisfy it if `Presentation` is constructible. | `ActivityPresentation` gains one requirement, `init()` (the presentation's default configuration); `ZTronTimerActivity()` and `ZTronAlarmKitActivity()` call it. `CountdownPresentation()` already existed. The parameterised `init(_ presentation:)` stays the documented entry point. |
| C-3 | 2026-12-12 | §3.2 (resources) | A SwiftPM resource bundle whose root holds a `Resources/` folder (`.copy("Resources")`) is rejected by codesign on the iOS simulator ("bundle format unrecognized, invalid, or unsuitable"). | `Package.swift` declares `.process("Resources")`; the two CAF files are flattened into the bundle root and read with `Bundle.module.url(forResource:withExtension:)`. The repository tree is unchanged. |
| C-4 | 2026-12-12 | §4.3 (DST wording) | With the mandated call (`nextDate(after:matching:matchingPolicy: .nextTimePreservingSmallerComponents, repeatedTimePolicy: .first, direction: .forward)`, Swift 6.3.1 Foundation) a local time inside a spring-forward gap resolves past the gap with its minute preserved: a 02:30 alarm fires at 03:30 CEST (01:30Z) on 2026-03-29 in Europe/Rome and at 03:30 EDT (07:30Z) on 2026-03-08 in America/New_York; 02:00 fires at 03:00. A repeated fall-back time fires at its first occurrence, as written. `nextDate` returns `nil` for instants beyond about 1e15 s from the reference date and for non-finite dates. | §4.3's "resolves to the next existing minute" reads as "the next existing time with the same minute". The T-SCH-1 fixtures in `Tests/ZTronLiveActivitiesCoreTests/OccurrencesTests.swift` assert these instants; `Occurrences.clock` ends its walk when `nextDate` is `nil` (an empty result, never a trap). The §4.3 rules are otherwise unchanged. |
| C-5 | 2026-12-12 | §4.2 (`Alarm` constructors) | Swift matches unlabeled arguments positionally and never skips a defaulted unlabeled parameter: `Alarm.countdown(.minutes(10))` binds the span to `id` and fails with "missing argument for parameter #2", so the defaulted `id` of `countdown(_:_:)`, `at(_:_:)` and `every(_:_:)` is unreachable at any call site (`at(_:hour:minute:)` is fine: its later parameters are labelled). | `Alarm` gains three forwarders that give the fresh id the signatures promise: `public static func countdown(_ span: Span) -> Alarm`, `public static func at(_ date: Date) -> Alarm`, `public static func every(_ interval: Span) -> Alarm`, each calling the two-argument form with `.unique()`. The two-argument signatures are unchanged; T-API-1 reads §4.2 together with this row. |
| C-6 | 2026-12-12 | §13.2 (P2 fixtures: 3 s mp3) | CoreAudio decodes MP3 but ships no MP3 encoder, and the build protocol allows no tooling installs (§13.1 rule 8), so a 3 s MP3 fixture cannot be generated on the host like the wav/aiff/caf/m4a fixtures are; committing a binary is also excluded by the P2 row. | T-SND-1's MP3 case (`SoundDecodeTests.decodesMP3FromEnvironment`) reads the fixture path from `ZTRON_MP3_FIXTURE` and carries `.enabled(if:)`, so it is reported **skipped**, not passed, wherever the variable is unset (CI included); the other four containers run everywhere. Verified locally on 2026-12-12 with a 36.5 s stereo 44.1 kHz MP3 (735 130 bytes, outside the repository): decoded through `AVAudioFile`, notification variant 29.5 s = 1 300 950 frames of 16-bit stereo CAF (exactly the header's estimate), test wall time 0.9 s in a debug build. |
| C-7 | 2026-12-12 | §3.2 (`Sound/`) | `SoundPipeline.swift` would pass 300 lines with decoding, resampling, shaping and CAF writing in one file. | Two internal files join the `Sound/` folder: `Sound/SoundDecoding.swift` (`SampleBlock`, the `SoundFailure` error funnel, `AVAudioFile` chunked reads, `AVAudioConverter` resampling) and `Sound/SoundWriting.swift` (clamping, downmix, fade, 16-bit and float32 buffers, temp-file-then-rename CAF writes). `SoundPipeline.swift` keeps `prepare(_:in:)` and the per-case orchestration; `SoundStore.swift` and `SoundDigest.swift` are as listed. No new `package` or public type is introduced. |
| C-8 | 2026-12-12 | §6.1 (background time) | `ProcessInfo.performExpiringActivity(withReason:using:)` exists only on iOS and takes a synchronous block; the engine's work is asynchronous actor code and the Core module must compile and run its tests on macOS. | `Engine.withBackgroundTime(_:_:)` wraps the fire loop's wake handling and the intent-mailbox stop. Under `#if os(iOS)`, when the engine believes the scene is not active, it calls `performExpiringActivity` with a block that parks on a `DispatchSemaphore` until the asynchronous work returns (the one way to keep the assertion alive around an `await`); the expiry call (`expired == true`) returns at once, because the registry is already written atomically after every mutation, so nothing is left to persist. On macOS the work simply runs. The semaphore is a platform-API handshake, not a lock around engine state (§2.1 "locks" is about state protection). |
| C-9 | 2026-12-12 | §5.1 (`ClockBackend`) | §4.6 step (4) compares the registry against `AlarmManager.shared.alarms`, but the frozen protocol exposes only `updates`, whose rung-side diff cannot know the ids a previous process life registered. | `ClockBackend` gains `func scheduledIDs() async -> Set<AlarmID>?` with a default implementation returning `nil` ("unknown, no comparison"), per the §5 evolution rule. The engine calls it once per reconciliation; the AlarmKit rung (P6) answers with the ids of `AlarmManager.shared.alarms`, the fakes with what they hold. `updates` still carries `.alerting` / `.removed` while the app is alive. |
| C-10 | 2026-12-12 | §3.2 (`Engine/`), §6.1 | The engine actor would pass 300 lines in one file; the app module's fire-and-forget calls (`Task { await engine.activate() }`) do not care whether `activate` is `async`; tests need to release engines and to tell the engine about the scene. | `Engine.swift` keeps state, lifecycle, tickets and `remove(at:)`; the rest is split into `Engine+Scheduling.swift` (schedule, stop, cancel), `Engine+Materialization.swift` (slot plan diff against the system's pending requests), `Engine+Firing.swift` (the fire loop), `Engine+Activities.swift` (Live Activities, keep-alive), `Engine+Reconciliation.swift` (§4.6 steps), `Engine+Observation.swift` (streams, observers, clock updates), `Engine+Authorization.swift` (§6.3). Package-level API added to `Engine`: `init(services:calendar:)` (the calendar defaults to `.autoupdatingCurrent`; tests inject a fixed one), `activate() async`, `shutdown()`, `setForeground(_:) async`, `reconcile()` asserts the foreground. Registry failures (incompatible version, unreadable file, failed write, sound GC failure) reach the global stream as `.failed` under `RegistryStore.sentinelID == AlarmID("ztron.registry")`. |
| C-11 | 2026-12-12 | §4.1, D-6, D-8, §4.6 (identifiers, occurrence numbers, I-6) | One repeating `UNTimeIntervalNotificationTrigger` stands for every occurrence of an unbounded periodic alarm, so no 1-based occurrence number names it; a weekly calendar trigger persists across weeks, so a positional number would churn identifiers every week; and the one removal seam of §5.2 removes pending **and** delivered notifications, so a delivered weekly or repeating notification cannot be removed to keep I-6 without killing its standing trigger. | Identifiers stay `ztron.<id>.<occurrence>.<burst>`; the repeating trigger is `ztron.<id>.0.0`, a weekly trigger's occurrence number is its Calendar weekday (1 … 7) and `.fired(occurrence:)` reports that number, periodic occurrences use `k`, every other one-shot 1. Delivered notifications are never removed by discovery; recurring alarms keep their latest fired occurrence as a tombstone (`fired == true`, holding only standing identifiers) so a delivered notification found again is not a second fire; completion without user action removes burst siblings only (the `.0` stays as the record of the fire); stop and cancel clear every request of the alarm but keep a weekly or repeating standing trigger on stop. |
| C-12 | 2026-12-13 | §3.2 (tree), §13.2 P4 ("`xcodegen` test host") | §3.2 names no folder for the test host, and the hosted T-SYS tests need a real `UNUserNotificationCenter` (unhosted on a simulator, `UNUserNotificationCenter.current()` traps) and a granted permission that `xcrun simctl privacy` cannot set (no notification service). | A top-level `TestHost/` folder joins the tree: `TestHost/project.yml` (xcodegen 2.49; `xcodegen generate --spec TestHost/project.yml` writes the git-ignored `TestHost/ZTronTestHost.xcodeproj`), `TestHost/App/` (a SwiftUI host, bundle id `com.ztron.liveactivities.testhost`, deployment 15.0, `NSSupportsLiveActivities`, `UIBackgroundModes: [audio]`, `ZTronLiveActivitiesURLScheme`, `CFBundleURLTypes`; `App.init` runs `activate()` per Appendix D; launch arguments `--request-authorization`, `--schedule <s>`, `--pending-count`; an on-screen event log), `TestHost/UITests/` (grants the permission by tapping Allow on the springboard alert), `TestHost/TerminationUITests/` (T-SYS-5: schedule, terminate, relaunch, one `.fired`, `.completed`, zero pending). The hosted unit test target compiles `Tests/ZTronLiveActivitiesTests` in place with `-package-name ztronliveactivities`, so the T-SYS files live in the frozen tree; each T-SYS suite is `.enabled` only inside the host (`Bundle.main.bundleIdentifier`) and, where rung D is needed, only once notifications are authorized, so `xcodebuild test -scheme ZTronLiveActivities-Package` on every leg reports them skipped, never failed. Scheme `ZTronTestHost` test order: grant UI test → hosted unit tests → termination UI test (`xcodebuild test -project TestHost/ZTronTestHost.xcodeproj -scheme ZTronTestHost -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.2' -parallel-testing-enabled NO -jobs 3`, CI job `sim-min`). |
| C-13 | 2026-12-13 | §3.2 (`ZTronLiveActivitiesWidget/`) | `CountdownPresentation.swift` would pass 300 lines with the lock-screen layout, the seven island regions and the pieces they share in one file. | Three internal files join the folder (as C-7 did for `Sound/`): `CountdownLockScreen.swift` (the lock-screen row, the phase line, the pulsing "Time's up" banner), `CountdownIsland.swift` (compact leading, minimal, expanded leading and center), `CountdownParts.swift` (`CountdownDisplay`, the §8.6 reading of a snapshot — a stale `.counting` shows as "Time's up" without animation; the live countdown text and progress with their pre-16 fallbacks; the artwork tile; the Stop control: `Button(intent:)` on 17+, `Link` to the scheme on 16.2 … 16.x, nothing otherwise). `CountdownPresentation.swift` keeps the public type, its verbs, the eight region functions and a `package static func accessibilityLabel(for:now:)` that T-WDG-3 asserts ("Timer <title>, <remaining> remaining" with the system's `DateComponentsFormatter` wording, "Timer <title> finished" once ringing, stale or done). No public type is added. |
| C-14 | 2026-12-13 | §2.1 (sleeps), §8.5 | `StopAlarmIntent.perform()` must give up after `IntentMailbox.timeout` (2 s), which needs a sleep; the Activity module cannot reach `Probes/SystemTimeSource.swift` (app module; §3.1 forbids the dependency), and AppIntents constructs the intent, so no `TimeSource` can be injected. | `perform()` installs the `stopHandled` observer first (an answer cannot be missed), posts `stopRequest`, then races the observation against `ContinuousClock().sleep(for:)` in a task group (iOS 16+ API; the intent is 17+) and returns `.result()` either way. This is the one sleep outside `Probes/SystemTimeSource.swift`. `scripts/bans.sh` already permits it — it greps the `Task.sleep`, `Timer` and `asyncAfter` spellings — and is not weakened. T-ACT-4 asserts a prompt return when answered and a return between 1.8 s and 4 s when nobody answers or another id is answered. |
| C-15 | 2026-12-13 | §8.1 (`artwork(maxPixels:)`), Appendix D step 4 | The widget extension sees neither `HostManifest` nor `AlarmServices.appGroupURL`; the only channel to the App Group is the extension's own `Info.plist`. | `ArtworkStore.main` (package) resolves the container once from `Bundle.main.infoDictionary["ZTronLiveActivitiesAppGroup"]` through `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`; `ActivitySnapshot.artwork(maxPixels:)` decodes through it with `CGImageSourceCreateThumbnailAtIndex` and is `nil` without a name, a key, a container or a file (never a trap, R-28). The extension's Info.plist therefore MUST repeat `ZTronLiveActivitiesAppGroup` — Appendix D step 4 says so and step 2 lists the app's copy; the README (P10) copies both. `AlarmCenter.storeArtwork` writes through `ArtworkStore.write`: CoreGraphics scaling to ≤ 512 px, ImageIO PNG into a temporary file, `rename` into `Artwork/<name>.png`; the name is clipped to 64 characters as `Alarm.artwork(_:)` clips it and refused (`.backend`) when empty or holding `/`. |
| C-16 | 2026-12-13 | §13.2 P5 (T-ACT-1), D-9 (probe result) | T-ACT-1 can only assert the `.requested` path if the simulator allows Live Activities; the spec left the simulator's answer open. | Probe result, 2026-12-13, test host `com.ztron.liveactivities.testhost` (`NSSupportsLiveActivities = YES`): `ActivityAuthorizationInfo().areActivitiesEnabled` is **true** on both 18.2 simulators, iPhone 16 and iPhone SE (3rd generation), so T-ACT-1 asserts the full path — `.liveActivity(.requested(id:))` with the activity in `Activity<TimerActivityAttributes>.activities` (attributes, `.counting` state, `staleDate = fire`, `relevanceScore 1`), `update` to `.ringing` at the in-process fire (`.fired`, `.liveActivity(.updated)`, `.ringing`), `end(.immediate)` on `stop` (`activeIDs()` empty within 5 s), `.deferred("the next fire is more than 8 hours away")` for a 9 h countdown. The test keeps its `else` branch (asserting `.deferred("live activities are not authorized")`) for a simulator that answers `false`. T-ACT-2 measured 1 104 bytes of attributes at every cap (120-character title and subtitle, 64-character artwork name, 128-byte id of four-byte scalars, its 430-character stop link) and 47 … 102 bytes per content state: 1 206 bytes for the largest payload, 1 377 for attributes plus every state, against the 4 096 cap. |
| C-17 | 2026-12-13 | §3.2 (`Rungs/`), §5.1, §7.2, Appendix C-12 (test host) | `AlarmID.alarmKitUUID` is a one-way SHA-256 (§4.1) and `AlarmManager.alarms` returns UUIDs only, so `scheduledIDs()` (C-9) and the `alarmUpdates` diff need a UUID → `AlarmID` map that outlives the process; a stored property cannot be less available than its owner, so `SystemClockBackend` cannot hold an `AlarmKitRung` (26.0) value; and the E-2 harness must force the A1 sound placement from the test host without a global. | `Rungs/AlarmKitIDStore.swift` joins the tree: a `package actor` (iOS 15, Foundation only) persisting `{uuid: {id, recordedAt}}` to `Library/Application Support/ZTronLiveActivities/alarmkit-ids.json` beside the registry (same sorted-keys encoder, `.atomic` writes; an unreadable or newer file reads as empty), written before every `AlarmManager.schedule`, pruned at `cancel` and when the diff reports a removal — an entry recorded after the snapshot that still held the alarm is the replacement's new alarm (§4.1) and is kept, which also tells that removal apart from a user's. It carries the E-2 seam (`AlarmKitSoundPlacement`: `.standard` = §4.4 rule, `.librarySounds`, `.librarySoundsWithoutExtension`; `lastScheduledConfiguration`). `SystemClockBackend(storageURL:)` owns one store per services value and builds `AlarmKitRung(store:)` per call; `SystemServices` passes its `storageURL`. Test host: `NSAlarmKitUsageDescription`, `TestHost/App/Resources/testhost-chime.caf` (a copy of `ztron-default.caf`, the A2 fixture), the app target compiled with `-package-name ztronliveactivities` (the probe reaches the seam), launch argument `--alarmkit-probe <seconds>` (+ `--without-extension`), and the grant UI test answers every springboard alert: the notification alert lists Allow last, the AlarmKit alert lists it **first** (iOS 26.4.1 simulator) and is recognised by the usage description it shows. `SystemHarness(alarmKit:)` defaults to a manifest without the key, so the T-SYS suites keep rungs C/D/E on the 26.4 leg; T-AK suites pass `true`. The 26.4 destination needs the runtime's full version: `OS=26.4.1` (CI reads it from `simctl`). |
| C-18 | 2026-12-13 | §2.3 F-4, §7.2, §4.2 (`.ringing`) | Facts found on the iOS 26.4 SDK and the 26.4.1 simulator while building rung A: (a) `AlarmPresentation.Alert.init(title:stopButton:secondaryButton:secondaryButtonBehavior:)` is `deprecated: 26.1` ("stopButton is deprecated and will no longer be used"; a 26.1+ `init(title:secondaryButton:secondaryButtonBehavior:)` replaces it) and the `stopButton` getter is deprecated outright; (b) `AlarmManager.schedule` rejects a `.fixed` or `.relative` alarm whose `AlarmPresentation` carries a `countdown` presentation (`Error Domain=com.apple.AlarmKit.Alarm Code=0 "(null)"`), while a countdown alarm with one is accepted; (c) `cancel(id:)`/`stop(id:)` of an alarm the system does not hold throw the same `com.apple.AlarmKit.Alarm` code 0 with no text; (d) a 3 s countdown reaches `state == .alerting` on the simulator and the `alarmUpdates` `.alerting` can precede the engine's own fire-loop wake for the same occurrence. | (a) The rung keeps the §7.2 init (deployment target 15: no warning; on 26.1+ the system draws its own Stop button, so `AlarmButton("Stop", .white, "stop.fill")` is advisory) and no test reads `stopButton`. (b) `AlarmKitRung.attributes(for:)` attaches `countdown: .init(title:)` only when the schedule is `.countdown`; `.fixed`/`.clock` alarms carry `alert` alone (T-AK-2 asserts the stored `.fixed(date)` and `.relative(time, .weekly([...]))`/`.never`). (c) `AlarmKitRung.isMissingAlarm` treats `com.apple.AlarmKit.Alarm` code 0 (and any "not found" text) as "not held": `cancel`/`stop` return without throwing; every other error is `.backend`. (d) I-6 holds through either path (`marking(fired:)` is first-wins); the `.alerting` path emits `.fired`, `.ringing` without rung E (the P3 engine, §4.2 "AlarmKit `.alerting` observed"), so a host `stop` after it completes the one-shot with `.completed` and no `.stopped(.host)`, while the user's Stop (`AlarmManager.stop`) arrives as `.removed` → `.stopped(.user)`, `.completed`; the hosted tests accept both fire orders. |
| C-19 | 2026-12-13 | §7.2 (G6 sound probe), §4.4 row A, Appendix E-2 | E-2 on the iPhone 17 simulator (iOS 26.4.1, 2026-12-13; the device run is the author's, `Documentation/probes.md`): a 15 s alarm-grade `.pcm` countdown forced to `.named("ztron-<digest>.caf")` — the file in the app container's `Library/Sounds` — was accepted by `schedule`, fired on time (the engine reported `fired 1`, `ringing 1`), and SpringBoard's tone player resolved and loaded that very file (`External sound url: …/Library/Sounds/ztron-<digest>.caf`, `TLAlertConfiguration type = alarm; externalToneFileURL = …; shouldRepeat = YES; shouldIgnoreRingerSwitch = YES`, `_canPlayToneAsset … Can play!`, `Successfully bypassed ringer switch policy`, category `AVAudioSessionCategoryAlarm`); the same with `.named("ztron-<digest>")` (no extension) logged `External sound url: nil` and loaded no external tone. A2 (`.named("testhost-chime.caf")`, bundled) is accepted by `schedule` (T-AK-2). No sound can be heard from the simulator. | Recorded: **`A1 = pending device check`** — simulator reading `yes` with the `.caf` extension, `no` without it (F-18 confirmed). `AlarmKitRung.librarySoundsHonoured` stays **`false`**: the A2/default rule of §4.4 is in force (`Delivery.customSoundInBackground` true on rung A only for a bundled caf/wav/aiff). When the device rows of `Documentation/probes.md` read `yes`, flipping the constant to `true` is the only change (the name keeps its `.caf`), and this row is amended with the device result. |
| C-20 | 2026-12-13 | §4.4 rule 6, §4.6 step (6) (Core, `Engine`) | The E-2 probe found `Library/Sounds` empty under the alarm it had just scheduled: `schedule` writes the sound files, then suspends on the system (`clock.schedule`, `notifications.add`) before the registry holds the alarm; a reconciliation interleaving there (`activate()` still reconciling in the test host, or a foreground reconciliation) ran the sound GC against a registry without the alarm and deleted the files. The failing Core test `ReconciliationTests.soundGarbageCollectionSparesPlacementsInFlight` names the engine. | `Engine.placing` counts the digests of placements in flight (incremented after `SoundPipeline.prepare`, decremented when `place` returns); step (6) keeps `registry digests ∪ placing`. No API change; Core stays 100/100. |
| C-21 | 2026-12-13 | §9.2, §6.1 (Core, `Engine`), §3.2 (`SwiftUI/`) | §9.2 asks every modifier to reconcile and probe when the scene becomes active, coalesced to one run per activation across all modifiers, but the engine had no seam for it (`reconcile()` always runs) and SwiftUI state may come from `@State`/`@Binding`/`@Environment`/`.task(id:)` only. | `Engine` gains `package func sceneDidActivate() async`: it asserts the foreground and runs one §4.6 reconciliation per distinct activation; a call arriving while a reconciliation started by `sceneDidActivate` is in flight awaits that same task instead of starting another, a call after it finished starts a new one; `reconcile()` keeps its meaning. `SwiftUI/SceneActivation.swift` joins the tree: the internal `SceneActivation` modifier every §9 modifier carries, `.task(id: scenePhase)` → `.active` → `sceneDidActivate()`, `.background` → `setForeground(false)` (D-9, §6.4); it runs on appear with the current phase, so a modifier appearing while the scene is active counts as an activation (coalesced with the others appearing in the same update). The Core test `SceneActivationTests` (fakes) and the hosted `SceneActivationHostedTests` assert one probe for five concurrent calls and a second for a later one; `ModifiersUITests` asserts one `audibility` emission per home → activate cycle with four modifiers on screen. Core stays 100/100. |
| C-22 | 2026-12-13 | §9.1, §9.3 (`AlarmCountdown`) | SwiftUI's countdown texts have no "always show hours" option: `Text(timerInterval:pauseTime:countsDown:showsHours:)`'s `showsHours` (default `true`) means "include an hours component when more than 60 minutes remain", and `Text(_:style: .timer)` (15) has no option at all. T-UI-4 and T-AVL-1 must render both §9.3 branches and the "Ringing"/"Done" states on one runtime. | `showingHours()` draws a leading "0:" beside the live text while less than an hour remains and drops it at the hour boundary through `TimelineView(.explicit([fire − 1 h]))` (one re-evaluation at that instant, no polling; §9.2 allows `TimelineView`); the default shows SwiftUI's own behaviour (hours from one hour up). Package seams on `AlarmCountdown`: `usingTimerInterval(_:)` (`false` forces the 15 branch on 16+), `init(_:fixed:)` over the package `Phase` enum (`idle`, `counting(start:fire:)`, `ringing`, `done`), and `static func phase(for: AlarmTicket?)` (no ticket → idle "--:--", a next fire → counting, no fire left → ringing). The view follows the id on the global `events` stream (which outlives the id's lives) and re-reads the ticket on `.scheduled`/`.cancelled`/`.stopped`. Public surface unchanged. |
| C-23 | 2026-12-13 | §7.5 (probes), §6.3, Appendix E-1 | The simulator has no ringer switch (`SIMULATOR_DEVICE_NAME` set), so E-1 cannot be measured in the build run; the §7.5 preconditions need a read on the ringer; `INFocusStatusAuthorizationStatus.restricted` has no §4.2 counterpart named in §7.5. | Thresholds recorded as **frozen defaults 100 ms / 350 ms pending the device measurement** (`Documentation/probes.md`, E-1 table with blank device rows; the test host's `--silent-probe <count>` prints min/median/max of `SilentModeProbe.measure()` and the blocker). Simulator result: `.unknown` by precondition (`SilentModeProbe.blocker() == .simulator`, nothing played; T-PRB-1). `SilentModeProbe(ringer:)` reads `AudioRinger.isRinging`, `isKeepingAlive` and the new package `holdsAudioSession` (a ring or the keep-alive loop exists, playing or paused) — the ringer checks come first so T-PRB-1 asserts `.ringerBusy` on the simulator too; `SystemAudibilityProbe(ringer:)` is built by `SystemServices.init` over its ringer. The probe suspends on `AudioServicesPlaySystemSoundWithCompletion`'s callback through a checked continuation, resumed exactly once (AudioToolbox always completes a played sound, muted or not); it has no time source and never sleeps. `FocusProbe.status`: `restricted` → `.unavailable` (the user cannot grant it; `.denied` would suggest Settings), `notDetermined`/`denied`/`authorized` as named, `@unknown default` → `.unavailable`; `FocusProbe.focus(_:isFocused:)` is the §7.5 mapping as a pure function (T-PRB-2). |
| C-24 | 2026-12-13 | §9.2 (`.alarm`, `onAlarmEvent`, `onAudibilityChange`), §3.2 (`SwiftUI/`) | §9.2 leaves open how the modifier tells its own binding writes from the host's, what a changed `Alarm` compares against after a relaunch (a restored `.pcm` ticket reports `.prepared`), what `.cancelled` means during a replace, and what `onAlarmEvent` does once `events(of:)` finishes. | `SwiftUI/AlarmBindingDriver.swift` joins the tree: the package value `AlarmBindingDriver` with pure transitions — `appear(scheduled:alarm:)` (the binding takes the registry's answer), `transition(wanted:alarm:scheduled:) → .schedule / .reschedule / .cancel / .none` (a change equal to the last value the modifier itself wrote is ignored unless the alarm value changed; the alarm is compared against the value the modifier last worked with, never the ticket's), `observe(_ event:)` (`.scheduled` → `true`, `.cancelled`/`.completed` → `false`, the `.cancelled` of a re-schedule under way → nothing), `failed()` → `false`, `disappear()` → `.none` (T-UI-2). `AlarmModifier` asks the registry (`ticket(id)`) before every transition and follows the id on the global stream. `onAlarmEvent` subscribes to `events(of:)` and subscribes again when that stream finishes (`.cancelled`/`.completed`), so the id's next life is observed too. `onAudibilityChange` subscribes first, then probes; a stream value equal to the last delivered one is skipped (the forced probe of appear is delivered once). Public signatures unchanged (T-API-1). |
| C-25 | 2026-12-13 | §8.7 (`Button(intent:)` gate), Appendix C-12 (test host), §13.2 P7 (T-AVL-1 placement) | T-AVL-1 must render the 16.x `Link` branch on the 18.2 legs; `StopControl` is internal to the Widget module, which the app-module test bundle cannot import; the §9 modifiers need a hosted screen for the end-to-end test. | `StopControl` gains `init(snapshot:accent:compact:prefersIntent:)` with `prefersIntent` defaulting to `platformHasIntents` (`true` from 17); `false` renders the link on any runtime (`StopControlGateTests`, Widget bundle). T-AVL-1 is one suite, `AvailabilityGateTests` (app bundle), one test per §8.7/§9.3 row named after the row; the rows whose branch lives elsewhere name the covering test in the suite's header table and in the test name. Test host: launch argument `--ui` shows `TestHost/App/ModifiersView.swift` (SwiftUI only: a `Toggle` bound through `.alarm(Alarm.countdown("ui", .seconds(8)), isActive:)`, `AlarmCountdown("ui")`, `onAlarmEvent("ui")`, `onAlarmEvents`, `onAudibilityChange`, a "Cancel from engine" button, and `reconcileCount` = emissions of `audibility` since appear, one per probe); `--silent-probe <count>` is the E-1 harness; `TestHost/UITests/ModifiersUITests.swift` runs after the grant test on both legs. |
| C-26 | 2026-12-13 | §7.6, §3.2 (`Rungs/`), §5.1 (`cancel`/`stop`), Appendix C-17 | Facts met while building rung B: (a) its logic must be testable without the framework and without a ≤ 16.4 device (none exists on the build machine), so the dynamic lookup needs a seam; (b) `scripts/bans.sh` allows private-API text only in `Rungs/PrivateClockRung.swift`, which would pass 300 lines with the seam, the real conformer, the eligibility machine, the mapping and the rung; (c) `ContinuousClock` is iOS 16+ and the package floor is 15; (d) the Clock hands out its own alarm ids (unlike `alarmKitUUID`), so the UUID → `AlarmID` map must be reversed inside the synchronous `cancel`/`stop`; (e) a Clock alarm names a time of day, never a date; (f) the completion-block variants `addAlarm:withCompletionBlock:` / `alarmsWithCompletion:` are asynchronous behind a synchronous seam. | `PrivateClockRung.swift` holds `package protocol PrivateClockRuntime: Sendable` (`operatingSystemVersion`, `uptimeNanoseconds`, `loadFramework`, `resolveClasses`, `resolvedSelectors`, `addAlarm(title:hour:minute:weekdays:enabled:) -> UUID`, `alarms() -> [PrivateClockAlarm]`, `removeAlarm(id:)`, `dismissAlarm(id:)`; no class or selector object crosses it), the real conformer `SystemPrivateClockRuntime` (`dlopen`, `NSClassFromString`, `NSSelectorFromString`, `class_getMethodImplementation` + `@convention(c)` casts, `NSObject.Type.init()` for `alloc`/`init`, the §7.6 selector list recorded by `class_respondsToSelector`, a `DispatchGroup` wait bounded by the 2 s probe budget for the completion variants, the repeat bitmask guess Monday = bit 0 … Sunday = bit 6) and the generic `package struct PrivateClockRung<Runtime: PrivateClockRuntime>: ClockBackend`. A second flagged file without private text, `Rungs/PrivateClockState.swift`, holds `PrivateClockRules` (the 16.4.99 cutoff, the 2 s budget, `ztron-probe`, the 24 h one-shot horizon, `roundedToMinute`, `placement(for:calendar:)`, `isMissingAlarm`), the snapshots `PrivateClockAlarm` / `PrivateClockPlacement`, and `package actor PrivateClockState<Runtime>`: the once-per-process eligibility (`evaluate()` caches the first outcome: version ≤ cutoff — else the loader is never called — then load, classes, the E-3 probe with the elapsed time read from the runtime's `uptimeNanoseconds`, `DispatchTime` on the real conformer), the `report` the probe document quotes, the id map (`AlarmKitIDStore(storageURL:fileName:)`, `private-clock-ids.json`) and `schedule`/`scheduledIDs`. `AlarmKitIDStore` gains that `fileName:` parameter and `nonisolated uuidOnDisk(for:)` (the file is written before every `record` returns). `SystemClockBackend` owns one `PrivateClockState<SystemPrivateClockRuntime>` per services value, as C-17 does for rung A, consulted only below 26 and only under the flag. Mapping: `.clock(h, m, days)` → hour, minute, days; `.countdown`/`.fixed` → the first occurrence rounded to the nearest minute (half a minute rounds up), pushed to the next minute when the rounding lands at or before `scheduledAt`, refused with `.backend` beyond 24 h so the ladder degrades (D-5); `.periodic` → `.backend` (D-6). `cancel` → `removeAlarm:` + forget, `stop` → `dismissAlarm:` (the entry stays), "not found" tolerated; `updates` finishes at once; `authorization()` / `requestAuthorization()` are `.authorized` when eligible, `.unavailable` otherwise; `sound:` is not read (system tone). |
| C-27 | 2026-12-13 | §13.2 P8 (T-PRV-2/3 "against a fake runtime"), §3.1 (the define), Appendix C-12 (test host) | The define reached only the app module, the tests must compile against the seam, and the hosted test bundle compiles the same test sources in default builds. | `Package.swift` gives `ZTronLiveActivitiesTests` the same conditional define. Verified 2026-12-13: `ZTRON_PRIVATE_ALARMS=1 xcodebuild build-for-testing -scheme ZTronLiveActivities-Package -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.2' -jobs 3` evaluates the manifest with the environment (`-DZTRON_PRIVATE_ALARMS` on the app module and on the test target), so the xcodebuild route is the one used, locally and in CI job `sim-private`; no `swift build --build-tests` fallback was needed. Caveat found the same day: Xcode plans package targets from a cache keyed by the manifest's content, not by the environment, so a default `xcodebuild` right after a flagged one (or the reverse) in the same DerivedData silently reuses the previous define (no recompilation at all); `touch Package.swift` and `-resolvePackageDependencies` do not refresh it. What does: removing `DerivedData/ZTronLiveActivities-*/Build/Intermediates.noindex/XCBuildData/PIFCache` (≈ 700 KB of project descriptions, verified: the two affected targets recompiled without the define and `defaultBuildHasNoPrivateRung` passed), changing the manifest's content, or a separate `-derivedDataPath`. CI runs each mode in its own job and is unaffected. `Tests/ZTronLiveActivitiesTests/PrivateClockRungTests.swift` with `Support/FakePrivateClockRuntime.swift` (scripted version, load, classes, selectors, held alarms, foreign alarms, failures, latency added to a fake monotonic clock on every call) holds `PrivateClockEligibilityTests` (T-PRV-2: above the cutoff with the loader never called, loader failure, missing classes, a 3 s probe, add/read-back/remove failures, a passing probe evaluated once, the disabled `ztron-probe` alarm, the real runtime version-gated on this simulator) and `PrivateClockConformanceTests` (T-PRV-3: rounding, countdown/fixed/clock/periodic mapping, the 24 h refusal, schedule → enabled alarm + recorded id, `scheduledIDs()` ignoring foreign alarms, `cancel`/`stop` against the fake's operations and the map, tolerated and propagated failures, a finished `updates`). `PrivateRungAbsenceTests.defaultBuildHasNoPrivateRung` exists in both builds: the default branch asserts the dispatch (`nil` below 26, `.alarmKit` on 26, `.backend` from `schedule`), the flagged branch is `.disabled`. `AvailabilityGateTests.gate_privateClock_*` (P7) no longer records an issue under the flag: it asserts the dispatch in both builds and, flagged, that the real runtime is version-gated. Counts on iPhone 16 (18.2): flagged, T-PRV-2 8 tests, T-PRV-3 7 tests, the absence test skipped, the app-module bundle 75 tests in 22 suites green; default, 60 tests in 20 suites green with the absence test passing. |
| C-28 | 2026-12-13 | §13.2 P8 (probe E-3), §7.6, Appendix E-3 | No device and no iOS ≤ 16.4 simulator runtime exist on the build machine (18.2 and 26.4.1 only), and the simulator has no path to `mobiletimerd` anyway. | Probe result **`unavailable (no device)`**: the rung is never eligible locally (the real runtime reports `version: 18.2.0 (cutoff 16.4)` → `ineligible … the loader was not called`); `Documentation/probes.md` E-3 has the device procedure (stock and entitled rows, the selector list with the argument-type and bitmask guesses to verify, the alarm-rings row) and blank result rows for the author. T-PRV-1 (`scripts/binary-strings.sh`, unchanged) passes both ways: default 0 hits, flagged 2 (the framework path; the 14-byte class names are small-string immediates, not C strings). |
| C-29 | 2026-12-13 | §11, §12.2 (jobs 2–5, 7, 9), §14 (digests), §2.2 (`Sendable`), §5.6 + R-02 (`SystemTimeSource`), §3.2 (`scripts/`, root), Appendix C-12 / C-25 (test host) | Facts met at P9. (a) `ContinuousClock` is macOS 13 / iOS 16 API: durations can be measured with it behind an availability check, but a timestamp that a fake or the ringer stores (T-PRF-1's issue time, T-PRF-2's silence) cannot be a `ContinuousClock.Instant` in code built for the macOS 12 / iOS 15 floor. (b) T-PRF-7 takes **214 ms** (median of 5 after 1 warm-up, `swift test -c release`, this Mac) against 200 ms, and the package adds nothing measurable to the call §4.3 mandates: the bare `Calendar.nextDate(after:matching:matchingPolicy: .nextTimePreservingSmallerComponents, repeatedTimePolicy: .first, direction: .forward)` costs ≈ 21–28 µs in Europe/Rome, ≈ 15 µs in UTC, ≈ 30 µs with `.autoupdatingCurrent`. (c) No MP3 encoder exists on the build machine (C-6). (d) T-PRF-8 needs a device (E-1, C-23). (e) The app module's rungs run only inside the test host, and Xcode keeps one coverage profile per simulator it ever tested in a DerivedData folder. (f) `llvm-cov` excludes whole files only, and a few internal paths could not be driven: `UNNotificationResponse` and `ActivityViewContext` have no public initialiser, `ArtworkStore.main` and `ActivitySnapshot.artwork(maxPixels:)` read the running process's `Info.plist`, an `@unknown default` never runs, CoreGraphics creates no empty `CGImage`. (g) `swift-api-digester` prints closure types without `@MainActor`, `@Sendable` or `@escaping`, and no tool prints raw values. (h) Job 5's subject, `Examples/DemoApp`, is P10 scope, while G9 asks for jobs 1–9. (i) The repository has no git remote, so GitHub Actions cannot run here. (j) T-PRF-6 measured 54–86 ms (Debug, medians of the four hosted runs before the change): `SystemTimeSource` slept with `Task.sleep(nanoseconds:)`, which Darwin schedules through `dispatch_after` with a leeway of a tenth of the delay (at most 60 s), so an in-process fire could come that late, against R-02's ±100 ms. (k) §2.2 makes every public type `Sendable`; `TimerActivityAttributes`, its `ContentState` and `ZTronLiveActivitiesIntents` were not (since P0), and the digests freeze the surface. (l) `ModifiersUITests` (C-25) had run on iPhone 16 and iPhone 17 only; on iPhone SE (3rd generation) the banner of life one's rung D notification, which `presentationOptions` shows in the foreground (§6.4), covers the switch and swallowed the second life's tap. (m) This machine has no iOS 15 simulator runtime (18.2 and 26.4.1 only), and §12.2 makes the 15.x leg conditional on a runner that has one. | **Budgets** (`Tests/ZTronLiveActivitiesCoreTests/PerformanceTests.swift`, `Tests/ZTronLiveActivitiesTests/PerformanceHostedTests.swift`, a `Support/Measure.swift` each): `ContinuousClock` around the call (a `DispatchTime` branch only for the floor) and `DispatchTime` uptime for stored timestamps (fact (a)); median of 5 after 1 warm-up; asserted in optimised builds only (`#if DEBUG` prints the medians instead). Host, `swift test -c release --filter Performance` (job 4): T-PRF-1 — `cancel` issued as `AlarmCenter.cancel` issues it (a `.userInitiated` task over the engine) while the fakes timestamp `remove(identifiers:)` and `clock.cancel` — returns in 0.003 ms and issues the removal 0.004 ms after returning (rung A: 0.003 ms and 0.008 ms); T-PRF-4 58.9 ms; T-PRF-5 save 12.7 ms, load 12.1 ms; T-PRF-7 214 ms against **400 ms**, the §11 200 ms loosened ×2 by this row (fact (b)). Simulator, iPhone 16 (18.2), the new test-host scheme `ZTronTestHostPerformance` (Release; `xcodebuild … -only-testing:ZTronLiveActivitiesHostedTests/PerformanceHostedTests ENABLE_TESTABILITY=YES`, testability switched on for the optimised package targets the hosted bundle `@testable`-imports): `AlarmCenter.cancel` returns in 0.013 ms; T-PRF-2 11.0 ms from the call to the player's `isPlaying == false` (`AudioRinger.lastSilence`, stamped right after `player.stop()`; the whole call with the session's release 11.1 ms: `AVAudioPlayer.stop()` itself takes the time on the simulator); T-PRF-3 with `TestHost/App/Resources/testhost-30s.m4a` (30 s stereo AAC, `afconvert`, fact (c)) 132 ms first (the pipeline alone 109 ms), 36 ms cached (the pipeline alone 1.0 ms); T-PRF-6 1.6 ms (fact (j)). T-PRF-8: `Documentation/probes.md` holds the device procedure (`--silent-probe 6`, which now also logs the runs in order, the first being the warm-up) and a blank row for the author's device, like E-1. **Fire precision** (fact (j)): `SystemTimeSource.sleep(until:)` sleeps in stages — 90 % of what is left while more than 100 ms is left, then the rest — so a deferral of a tenth of a stage can never carry a stage past the date and the last one leaves a few milliseconds at most; one code path on every OS version, re-reading the date before each stage. **Coverage** (`coverage-exclusions.md`, at the root as §3.2 lists it): `scripts/coverage-gate.sh` gains `--derived-data <dir>` (repeatable), merges the newest profile of each folder (the package-scheme run and the test-host run of one simulator) and reads every instrumented binary of both builds (fact (e)); an empty report fails. The gates run on job 2 (both 18.2 devices) **and job 3** (26.4): "the AlarmKit rung on legs < 26" is excluded below 26 and gated in full on 26.4, with the two Activity files that hold AlarmKit mapping (`ZTronAlarmMetadata.swift`, `ActivitySnapshot.swift`); "SwiftUI bodies" are the two `Widget` bodies, `Regions.swift` and `Snapshotting.swift`; "the private rung" is its two files in default builds (fact (f)). Internal seams, no public change: `AlarmCenter.handle(_:)` forwards to `handle(action:on:)`, which T-SYS-7 now drives with real presented notifications; `ActivitySnapshot.artwork(maxPixels:)` forwards to `artwork(maxPixels:in:)` (the store an autoclosure, so `ArtworkStore.main` is still resolved only for a named snapshot); `ArtworkStore.main` is `resolve(Bundle.main.infoDictionary)` with an injectable container lookup; AlarmKit's `.alert` and `@unknown default` share one `default` (both were `.ringing(since: now)`); `ArtworkStore.scaled` loses its empty-image guard. New tests: artwork write failures and `resolve`, the center's `reconcile`/`stop`/`cancelAll`/`authorization`, the environment key and modifier (read back below the modifier), ringer interruptions and the session's hand-back to `.mixWithOthers` (read from `AVAudioSession`), an unreadable playback file, `SilentModeProbe.measure()` completing on the simulator, a Live Activity ended with its final phase and still listed until `dismissAfter`, the default `keylineTint`, `Weekday`'s full Calendar numbering. Measured (lines / regions): 18.2 iPhone 16 — Activity 99.3 / 93.4, Widget 93.7 / 93.4, app module 94.4 / 87.9; 18.2 iPhone SE (3rd generation) — Activity 99.3 / 93.4, Widget 93.7 / 93.4, app module 94.4 / 87.9; 26.4.1 iPhone 17 — Activity 99.5 / 95.3, Widget 93.7 / 93.4, app module 94.8 / 89.3; every Activity file passes its per-file gate on each leg. **API digests** (§14, job 7): `scripts/api-surface.sh` extracts each module's public symbol graph (`swift-symbolgraph-extract -minimum-access-level public -skip-synthesized-members`, iOS 15 simulator build; Core again from the host build, which must match) and `scripts/api-surface-render.py` (new beside it) renders one line per declaration as Swift spells it — attributes, `async`/`throws`, accessors, defaults, `@available`, conformances and protocol roles as a trailing comment, enum cases in declaration order — so `Documentation/API/*.txt` reads line by line against §4.2, §5, §6.2, §8.1–§8.3, §9 (fact (g); the raw values stay pinned by the Core tests — `DeliveryTypesTests`, `WeekdayTests.sundayIsOne`, which now pins all seven days — and the script refuses public names with a leading underscore, which the graph hides). The digests are Xcode 26.4.1 / Swift 6.3.1 output, which job 7 selects when the runner has it; the `@Sendable` they print on §9.1's callbacks and the AppIntents conformances they list are the compiler's and the SDK's, not deviations. Equal to those sections means: the extra public symbols the earlier phases had left are `package` now (no public section lists them; package code and the hosted tests still use them) — `Alarm.titleLimit`, `.artworkNameLimit`, `.timeoutRange`; `AlarmID.maximumBytes`; `Ringing.isUntilStopped`; `Schedule.isPeriodic`; `Weekday.calendarWeekday`, `init?(calendarWeekday:)`; `PCMTrack.sampleRateRange`; `HostManifest.empty`; the initialisers of `Delivery`, `Audibility`, `Authorization`, `SoundAsset`, `Occurrence`, `NotificationRequestSpec` and `ScheduledAlarm.init(alarm:asset:scheduledAt:delivery:occurrences:liveActivityID:alarmKitID:keepAlive:criticalAlerts:)`; `Authorization.unavailable`; `SoundAsset.system`; `ScheduledAlarm.SoundOrigin`, `.soundOrigin`, `.alarm`; `Occurrences` (§4.3 is not a public section); `TimerActivityAttributes.init`, `ContentState.init(phase:)`, `ZTronAlarmMetadata.init`, `ActivityPhase.init(_:)`, `StopAlarmIntent.init(alarmID:)` (§7.2 names the last two as the rung's own constructions, not as public API) — and `TimerActivityAttributes`, its `ContentState` and `ZTronLiveActivitiesIntents` are `Sendable` (fact (k)). **CI** (facts (h), (i), (m)): job 4 `toolchain-newest` (newest Xcode 26 on the runner: build and Core tests with `-warnings-as-errors`, the host budgets in release); job 5 `external-conformer` — a consumer package the job writes beside the checkout depends on it by path and builds for the iOS simulator with `-warnings-as-errors` against the public products only (`MinimalPresentation: ActivityPresentation` with generic views, Appendix D's widget bundle and intents package, the chain, the center and the §9 modifiers); P10 points the job at `Examples/DemoApp`; job 7 `api-surface`; job 9 `tsan` (the Core tests under ThreadSanitizer); jobs 2 and 3 gain coverage and the gates, job 2 the Release budget step on iPhone 16 and an iOS 15 step that runs the package scheme when the runner has a 15.x runtime and otherwise records its absence. **Test host**: scheme `ZTronTestHostPerformance`; resource `testhost-30s.m4a`; `ModifiersUITests` repeats a flip until the switch reports it (fact (l)). Every job was run locally on 2026-12-13 (Xcode 26.4.1, Swift 6.3.1, this Mac): job 1 — 196 Core tests, Core 100 / 100; job 2 — iPhone 16 and iPhone SE (3rd generation) on 18.2: the package scheme (Activity 16, Widget 12, unhosted app module 71, Core 196 tests) and the test host (the grant, modifiers and termination UI tests, 71 hosted tests) green, the gates and the Release budgets as above, no iOS 15 runtime here; job 3 — iPhone 17 on 26.4.1: the same with T-AK, the gates as above; job 4 — zero warnings, the budgets as above; job 5 — the consumer builds with zero warnings; job 6 — clean; job 7 — clean, and an added public symbol makes it fail with a one-line diff; job 8 — default 0 hits, flagged 2; job 9 — 196 tests under ThreadSanitizer, no report; `sim-private` — the flagged package scheme on iPhone 16 (18.2) green, 86 app-module tests with T-PRV-2/3, the absence test skipped as designed. GitHub Actions itself has not run (fact (i)). |
| C-30 | 2026-12-13 | §13.2 P10, §14, §2.1 (bans), §2.2 (DocC; the 6.0 toolchain), §12.2 (jobs 1, 4–7, `toolchain-6-0`), §3.2 (`Examples/DemoApp/`), Appendix D, I-6, §4.6 (steps 1, 4; the `.fired` paths), D-5, §6.1, §6.3, §6.4, §4.2 (`AlarmTicket`, `AlarmError.alarmLimitReached`), Appendix C-17, C-18(d) | Facts met at P10. (a) At the start of P10, 193 public declarations in the symbol graphs had no doc comment; 15 of them are members the compiler synthesizes (Codable's `init(from:)`, `init(rawValue:)`), which have no source line to document. (b) Appendix D step 5 names `ZTronLiveActivitiesIntents`, which exists from iOS 17, inside an app whose deployment target is 15.0. (c) `Alarm.weekly(_:)` is variadic and replaces the day set (§4.2), so a set of days chosen at run time cannot be passed to it. (d) A widget bundle may hold one `ActivityConfiguration` per attributes type. (e) A simulator build signs ad hoc and injects the entitlements into the binary (`__TEXT,__entitlements`); a signed UI-test bundle needs an Info.plist. (f) The Focus-status prompt that `requestAuthorization()` raises (§6.3 step 3) came ≈ 6 s after the notification prompt was answered on the 18.2 simulator, longer than a UI test's usual wait for a next alert. (g) No Xcode 16 (Swift 6.0) exists on the build machine; the Swift 6.0 toolchain has no iOS 26 SDK, and the Activity, Widget and app modules import AlarmKit (§2.2). (h) On rung A the `.alerting` update marked the alarm's next unfired occurrence fired: when the in-process fire had marked the due one first (C-18(d)), the alert fired the next chosen weekday's occurrence as well (next week's for a one-day alarm) — a second `.fired` and `.ringing`, dated ahead, against I-6. (i) D-5's reconciliation moved an alarm whose rung was revoked to the first eligible rung, which is A when AlarmKit was authorized after the alarm took C or D; reconciliation schedules no system alarm, so step (4) then completed the alarm as deleted by the user. (j) `authorization` and `requestAuthorization()` passed the system's critical-alert setting through in every mode, so `bestRung` could name C for a center outside `withCriticalAlerts()`, where §6.3 reads `.unavailable`. (k) A rung that fails while `schedule` places the alarm (AlarmKit's `maximumLimitReached` included) hands it to the next rung at once; the fallback ends on E, which cannot fail, or in `.budgetExhausted`; no D-1 condition reads `liveActivities`. So `.alarmLimitReached` never reaches the caller and disabled Live Activities change no rung, while D-5 lists them among the causes and degrades "at the next reconciliation". (l) §6.4 calls the keep-alive loop "1 s"; §3.2 and §7.5 make `ztron-probe-silent.caf` 0.5 s of silence, and the ringer loops that file. (m) `AlarmTicket.occurrences` lists every unfired occurrence the engine holds, look-ahead dates without a system slot and every date on E included. (n) Weekly occurrence numbers are weekdays (C-11), so marking an occurrence by its number also flagged next week's same-weekday occurrence when a refresh had put both in the list. (o) A stop that came before the engine fired the due occurrence (AlarmKit's or a notification's Stop while the app was suspended) left it unfired: the fire loop then fired it and rang rung E after the Stop; a one-shot completed with no `.fired`. (p) An occurrence the system clock (A, B) rang while the app could not see it, beyond the lateness window, was dropped by a refresh — or its one-shot completed at step (1) — with no `.fired`. (q) The engine suspends between reading and writing: the fire loop held its due list and `now` across every fire (for as long as the process stayed suspended), `bring` wrote back an occurrence list computed before its `await`, `endRing` emitted `.stopped` only after awaiting the ringer, and a stop that landed in the fire before its ring started ended nothing — so a stop, alert, removal or replacement interleaving there produced a second `.fired`, a ring after Stop, a `.ringing` after `.stopped`, or no `.stopped`. (r) After AlarmKit's `.alerting` reported a fire (no rung E), nothing ended its `.ringing` with `.stopped` (C-18(d) recorded `.completed` alone after a host stop), and step (1) could complete such a one-shot while the system still rang it. (s) The demo's warnings-as-errors settings reach its own targets only, so with job 5 on the demo no job compiled the package's iOS modules with warnings as errors. (t) `simctl` names a point release by major.minor (`iOS 26.4 (26.4.1 - 23E254a)`), and xcodebuild needs the full version (C-17). (u) `bans.sh`'s second pass grepped six of the names §2.1 bans in every target; `[AnyHashable: Any]` is the type of Apple's `Notification.userInfo`, which the ringer tests build. (v) xcodegen's iOS presets set `TARGETED_DEVICE_FAMILY` and the app's `CODE_SIGN_IDENTITY` on each target, over project-level settings. (w) After a new `package` member of Core, Xcode built the test host's copy of the app module against the old Core module ("argument passed to call that takes no arguments") until the test host's DerivedData was removed; the package scheme and the demo built the same sources. | **DocC**: every public declaration written in the sources carries a doc comment (the 178 without one at the start included); four enums (`Audibility.SilentMode`, `Audibility.Focus`, `Authorization.Status`, `Weekday`) declare one case per line so each case carries its own comment (order and raw values unchanged; the digests are identical). Job 7 enforces it: `scripts/api-surface.sh` extracts the graphs with `-skip-inherited-docs` and fails, after every render including the host one, when `scripts/api-surface-render.py --undocumented` lists a source-located public declaration without a comment (fact (a)). **README**: the one-page interface (chain, center, modifiers, widget wiring), the delivery ladder with its guarantees as the code gives them, Appendix D (step 5 with `@available(iOS 17.0, *)`, fact (b)), the App Review risks of keep-alive (guideline 2.5.4) and of the private rung, development commands; its samples compile against the public products (app at iOS 15, widgets at 16.2, warnings as errors). **Examples/DemoApp** (xcodegen, `project.yml`; the generated project, Info.plists and entitlements are git-ignored): `HostIntents.swift` at its root, as §2.1's exception names it, `@available(iOS 17.0, *)`; `App/` — `DemoApp` (`activate()` in `App.init`, `.onOpenURL`), `HomeView` (`requestAuthorization()` on a button, authorization, audibility, artwork, every event), `TimerDemo` (`.alarm(_:isActive:)`, bundled chime, Live Activity with artwork, `AlarmCountdown`, optional ring-until-stopped), `ClockAlarmDemo` (presets mapped to literal `weekly(...)` calls, fact (c); `schedule`, `cancel`, the ticket's `Delivery`), `IntervalTrainerDemo` (`every(_:_:)` + `occurrences(_:)`, a `.pcm` beep, `keepingAliveInBackground()` through `.alarmCenter(_:)`), `DemoArtwork` (CoreGraphics, `storeArtwork`), `Resources/demo-chime.caf` (the A2 sound); `Widgets/` — `DemoWidgets` (`ZTronTimerActivity(CountdownPresentation())`, on 26 `ZTronAlarmKitActivity(MinimalPresentation())`, fact (d)) and `MinimalPresentation`, declared outside the package; `UITests/DemoUITests` answers every system prompt until the authorization shows (fact (f)), then runs a timer that fires and completes, a clock alarm scheduled and cancelled, an interval trainer started and stopped, retrying a tap a banner may cover. Info.plist keys and capabilities are exactly Appendix D steps 2–4 (Time Sensitive and Communication Notifications, App Groups, the audio background mode for keep-alive; no Critical Alerts); each target sets iPhone only and ad-hoc signing itself (facts (e), (v)). **CI**: job 1 builds with `-j 3`; job 4 also builds the package for the iOS simulator with warnings as errors (fact (s)); job 5 builds the demo and runs its UI test on the min leg (iPhone 16, 18.2) and the latest leg (iPhone 17, newest 26), replacing P9's stand-in consumer package (C-29); jobs 3 and 5 and job 2's iOS 15 step read the runtime's full version (fact (t)); job 6's second pass greps every name §2.1 bans in every target over `Tests/`, `Examples/` and `TestHost/` (word-bounded `UIApplication`, `UIScreen`, `UIDevice`, `UIWindow`, so XCTest's `XCUIApplication` passes; `AnyHashable` stays a library-only ban, fact (u)), and representables join the library pass; job 7 adds the DocC check; `toolchain-6-0` builds the package for the host and Core for the iOS simulator with the oldest Xcode 16 on the runner, warnings as errors, no tests (fact (g)). **Engine** (facts (h)–(j), (n)–(r); no public change; fixed in review rounds at P10 — the first five implemented, then reviewed, three of them regressing; the last items designed and pre-mortemed before coding, with characterization tests of the touched paths written first): an alert is the fire of the latest occurrence dated at or before now plus `deliverySlack`, and fires nothing when that one already fired (`Reconciler.alertedOccurrence`); D-5's target is the best eligible rung that needs no system alarm (C, D or E); `Engine.authorization(critical:)` and `requestAuthorization(critical:)` read `criticalAlerts` as `.unavailable` outside the mode (`AlarmCenter` passes its own; the ladder reads the system value with the alarm's flag, D-1). One helper (`Engine.markFired`) marks an occurrence fired by number and date (`Occurrence.isSame(as:)`), emits its `.fired` and records it in a per-wake log (`Scheduler.FiredLog`); the fire loop fires an entry only while its alarm generation (`scheduledAt`) is current, it is not logged and, if still listed, unfired (`Scheduler.stillDue`); a refresh never un-fires an occurrence. `stop` first reports every unfired occurrence dated up to now as fired, then ends the ring with one `.stopped(source)` — rung E's, a counted occurrence's, one AlarmKit's alert reported (remembered per alarm), or an in-flight fire's (recorded from its `.fired` until its ring starts; the fire then never starts the ringer, or silences it at once) — emitted before the ringer is awaited, so it precedes a concurrent `.completed` or `.cancelled`; the user removal from the clock follows the same rule, and `.stopped(.user)` there means a ring ended (§4.6 step (4)); stop, cancel and that removal act after their suspension only on the same alarm generation; `.ringing` goes out only while the fire's ring is still current. Reconciliation reports the missed fires of clock-rung (A, B) alarms before a refresh drops them or step (1) completes a one-shot, and step (1) leaves an alarm with an outstanding alert or an in-flight fire to its stop or its fire. The fire loop tops up and completes at the current time and judges lateness again right before and right after the ringer starts (§6.1: a fire beyond its window is `.fired` only). Its own top-ups, and a stop's or a cancel's once the loop runs, report every rung's missed recurring occurrences — what its late fire would have reported; activation and reconciliation keep the evidence-only rule (clock rungs and delivered notifications). The loop then completes or advances every alarm a refresh reported, at the end of its wake (at once for a report made outside a wake), skipping an alarm while rung E rings it, while its alert is outstanding or while an occurrence of it is still due; a stop, a removal from the clock and a cancel of a ringing alarm forget that owed step before they suspend. `bring` merges the identifiers it was granted into the current entry instead of writing back its snapshot. C-18(d) now reads: a host stop after AlarmKit's alert emits `.stopped(.host)` before `.completed` (`SystemAlarmKitTests` expects it in both orders). Tests: `ClockRungEdgeTests`, `FiredOnceTests`, `FiredOnceRaceTests`, `StopRingTests`, `StopOnceTests`, `InFlightFireTests`, `SuspendedWakeTests`, `OwedAfterStepTests`, `OwedAfterStepRaceTests`, `MissedReportTests`, `AuthorizationTests`, and the reorderings in `EngineReentrancyTests` and `ReconciliationTests` (an alert the system never sends, 5 min early, became one inside the slack). **Known gaps** (left open at P10; found by the reviews, most older than P10): two concurrent `schedule` calls for one id can leave two registry entries; a reconciliation that runs before the loop after a long process suspension drops the recurring C/D/E misses no delivery evidences, with no `.fired`, and step (1) then completes such a missed one-shot with `.completed` alone; keep-alive is not re-evaluated after the loop completes a reported alarm; a ringing alarm's miss that came before a host `cancel` (a replacing `schedule`, `cancelAll`) and that another alarm's top-up reports while the cancel waits for the ringer still gets the loop's owed step — `.completed` with a finished activity kept 15 min, an extra update, or a replacement's stream finished early — which needs a long process suspension in the middle of a wake; a stop that lands in a late fire's silencing of the ringer can cause a second `.liveActivity(.updated)`; `bring` can overwrite a concurrent D-5 degrade with its older delivery and keeps an older plan's request identifiers until the next top-up; `.alerting` does no top-up, so a weekly A alarm's next occurrence can be missing from its ticket until the next refresh; a weekly A/B alarm the user deleted before its date is reported fired when the app notices after the lateness window, and `cancel` of a due, unfired occurrence emits no `.fired`; the alert memory lasts one process; reconciliation and `place` judge with the `now` read before their first suspension; event orders in narrow windows (the fire's `.liveActivity(.updated)` after a `.stopped` that landed during it; a late Stop emits `.stopped` only when no top-up reported the missed ring first). **Readings** (facts (k)–(m)): D-5 reads as the code does — a revoked permission moves the alarm at the next reconciliation, a rung failing in `schedule` at once, both with `.degraded`; `.alarmLimitReached` stays in the frozen API and is never thrown; disabled Live Activities defer the activity (D-9) and keep the rung. §6.4's "1 s loop" is the 0.5 s file looped. `AlarmTicket.occurrences` is the unfired materialised dates; `Delivery.materializedOccurrences` counts those holding a slot. The doc comments and the README say so. **§14** is ticked where verified on 2026-12-14, every job run locally on the final tree (Xcode 26.4.1, Swift 6.3.1, this Mac): job 1 — 260 Core tests, Core 100 / 100; job 2 — iPhone 16 and iPhone SE (3rd generation) on 18.2: the package scheme (Activity 16, Widget 12, unhosted app module 71, Core 260 tests) and the test host (71 hosted tests; the grant, modifiers and termination UI tests) green, the gates Activity 99.3 / 93.4, Widget 93.7 / 93.4, app module 94.4 / 87.9 on both devices, the Release budgets T-PRF-1 0.014 ms, T-PRF-2 11.4 ms, T-PRF-3 117 ms first / 34 ms cached, T-PRF-6 1.9 ms; job 3 — iPhone 17 on 26.4.1: the same with T-AK, Activity 99.5 / 95.3, Widget 93.7 / 93.4, app module 94.8 / 89.3; job 4 — the host and iOS-simulator builds with zero warnings, T-PRF-1 0.003 / 0.010 ms (D) and 0.003 / 0.004 ms (A), T-PRF-4 108.7 ms, T-PRF-5 12.8 / 12.1 ms, T-PRF-7 214.4 ms (≤ 400); job 5 — the demo builds with zero warnings and its UI test passes on iPhone 16 / 18.2 (61 s) and iPhone 17 / 26.4.1 (62 s); job 6 — clean; job 7 — clean, the DocC check included; job 8 — default 0 hits, flagged 2; job 9 — 260 tests under ThreadSanitizer, no report; `sim-private` — the flagged package scheme on iPhone 16 (18.2) green, 86 app-module tests with T-PRV-2/3, the absence test skipped as designed. An unattended overnight pass of the same jobs under swap exhaustion (≈ 2.5 of 3 GB swap, legs 30× slower) failed every real-time hosted check — the simulator's audio output timing out after 15 s, late fires, UI toggles — and the failed legs passed when re-run under normal memory. GitHub Actions itself has not run (C-29 (i)). The 6.0 toolchain item stays open (`BLOCKERS.md`): `toolchain-6-0` needs a runner with Xcode 16; a static scan of `Sources/` and `Examples/` found no syntax newer than Swift 6.0, which is not a build. The device rows (E-1 thresholds, E-2 / A1, E-3, E-4, T-PRF-8) wait for the author's devices (`Documentation/probes.md`). |

## Appendix D — Host integration checklist (what the demo app does; README copies it)

1. **App target:** `import ZTronLiveActivitiesCore`, `import ZTronLiveActivities`. In `App.init()`: `AlarmCenter.system.activate()`. Somewhere user-driven: `await AlarmCenter.system.requestAuthorization()`. Add `.onOpenURL { _ = AlarmCenter.system.handle($0) }` to the root scene when a URL scheme is declared.
2. **Info.plist (app):** `NSSupportsLiveActivities = YES`; `NSAlarmKitUsageDescription` (rung A); `NSFocusStatusUsageDescription` (Focus probe, with the Communication Notifications capability); `ZTronLiveActivitiesAppGroup = group.<bundle>` (optional, artwork only); `ZTronLiveActivitiesURLScheme = <scheme>` plus the matching `CFBundleURLTypes` entry (16.x Stop link); `UIBackgroundModes = [audio]` only with `keepingAliveInBackground()`.
3. **Capabilities (app):** Time Sensitive Notifications (rung D breaks Focus); Communication Notifications (Focus probe); App Groups (if used); Critical Alerts entitlement only if Apple granted it (rung C) — then use `AlarmCenter.system.withCriticalAlerts()` everywhere the center is obtained.
4. **Widget Extension target** (deployment ≥ 16.2): `import ZTronLiveActivitiesWidget`; `@main struct HostWidgets: WidgetBundle { var body: some Widget { ZTronTimerActivity(CountdownPresentation()); if #available(iOS 26, *) { ZTronAlarmKitActivity(CountdownPresentation()) } } }`; same `ZTronLiveActivitiesAppGroup` key and App Group capability as the app when artwork is used.
5. **App Intents:** in the app target, `struct HostIntents: AppIntentsPackage { static var includedPackages: [any AppIntentsPackage.Type] { [ZTronLiveActivitiesIntents.self] } }` (Apple's required declaration; the existential is Apple's).
6. **Sounds:** bundled sounds are plain resources of the app target; for rung A2 keep a `.caf`/`.wav`/`.aiff` copy ≤ 30 s in the bundle.
7. **Private rung (sideloaded builds only):** build with `ZTRON_PRIVATE_ALARMS=1`, sign with the entitlement the probe reports as required (`Documentation/probes.md`), never submit such a build to the App Store.

## Appendix E — Device probe protocol (results go to `Documentation/probes.md` and Appendix C)

- **E-1 Silent-mode thresholds** (G7, two devices: one with a hardware switch, one with an Action Button): with the app foreground and no audio session active, run the probe 20× muted and 20× unmuted; record min/median/max completion times; the thresholds in §7.5 (≤ 100 ms ⇒ on, ≥ 350 ms ⇒ off) must separate the two populations with margin ≥ 100 ms, else the probe is reconfigured to return `.unknown` and Appendix C records the measurement.
- **E-2 AlarmKit custom sound placement** (G6, iPhone 17 simulator 26.4 and a 26.x device): schedule a 15 s alarm-grade countdown with `.named("ztron-<digest>.caf")` from `Library/Sounds`; lock; record whether the custom sound plays (`A1 = yes`) or the default does (`A1 = no`); repeat with the same file bundled (`A2`) and with the name without extension. Record `AlarmKitRung.librarySoundsHonoured`.
- **E-3 Private rung probe** (G8, device on iOS ≤ 16.4, sideloaded with and without the entitlement): framework load, class resolution, selector resolution list, add/read/remove round trip, time; record the entitlement that made the round trip succeed, or `unavailable`.
- **E-4 Break-through confirmation** (G6/G7): with Silent Mode on and a Focus active, confirm audibly: rung A rings; rung D does not ring but shows the time-sensitive banner; rung E rings while the app is foreground; the `onAudibilityChange` callback reports `.on`/`.active`.
