# Coverage exclusions (SPEC §12.2, P9)

The coverage gates of SPEC §12.2, locked at P9 (Appendix C-29). Lines and regions are measured by `llvm-cov`; Swift
emits no branch records, so regions stand in for branches (the ZTronPopoverKit rule).

| Module | Gate (lines / regions) | Kind | Where |
|---|---|---|---|
| `ZTronLiveActivitiesCore` | 100 / 100 | every file | host, `swift test --enable-code-coverage` (job 1) |
| `ZTronLiveActivitiesActivity` | 97.5 / 90 | every file | simulator legs (jobs 2 and 3) |
| `ZTronLiveActivitiesWidget` | 90 / 80 | module total | simulator legs (jobs 2 and 3) |
| `ZTronLiveActivities` | 90 / 80 | module total | simulator legs (jobs 2 and 3) |

On a simulator leg the package scheme (`ZTronLiveActivities-Package`: the Activity, Widget and unhosted app-module test
bundles) and the xcodegen test host (`ZTronTestHost`: the hosted app-module tests, where the real rungs run) both run
with `-enableCodeCoverage YES`; `scripts/coverage-gate.sh … --derived-data <package> --derived-data <host>` merges the
newest profile of each run with `llvm-profdata` and reads every instrumented binary of both builds, so a line counts as
covered when either run executed it.

## What is excluded

The three kinds §12.2 names, applied to whole files: the gate's `ignore-filename-regex` is `llvm-cov`'s only unit, so a
file that holds AlarmKit-only code beside 16.2 code (`ActivitySnapshot.swift`) leaves the gates below 26 as a whole and
is gated in full on the 26.4 leg (Appendix C-29 records this reading).

### SwiftUI bodies — every leg

| File | Why it cannot run in a test |
|---|---|
| `Sources/ZTronLiveActivitiesWidget/TimerActivityWidget.swift` | `ZTronTimerActivity.body`: an `ActivityConfiguration` whose closures only WidgetKit's activity host evaluates. |
| `Sources/ZTronLiveActivitiesWidget/AlarmKitActivityWidget.swift` | `ZTronAlarmKitActivity.body`, the same for `AlarmAttributes<ZTronAlarmMetadata>` (iOS 26). |
| `Sources/ZTronLiveActivitiesWidget/Regions.swift` | The `DynamicIsland` built inside the `dynamicIsland:` closure of those bodies. |
| `Sources/ZTronLiveActivitiesWidget/Snapshotting.swift` | `ActivitySnapshot.init(_: ActivityViewContext<…>)`: `ActivityViewContext` has no public initialiser and exists only inside those closures. |

The presentation views themselves are **not** excluded: `ImageRenderer` renders every lock-screen phase and every
island region of `CountdownPresentation` (T-WDG-1…3), and the mapping the context initialisers forward to,
`ActivitySnapshot.init(attributes:state:isStale:)` / `init(alarmAttributes:state:isStale:)`, is gated in the Activity
module on the 26.4 leg (below 26 its file is excluded, see the next section).

### The AlarmKit rung — legs below iOS 26 (iPhone 16 and iPhone SE (3rd generation) on 18.2)

| File | Why |
|---|---|
| `Sources/ZTronLiveActivities/Rungs/AlarmKitRung.swift` | Rung A, `@available(iOS 26.0, *)` throughout. |
| `Sources/ZTronLiveActivitiesActivity/ZTronAlarmMetadata.swift` | AlarmKit's `AlarmMetadata`, iOS 26. |
| `Sources/ZTronLiveActivitiesActivity/ActivitySnapshot.swift` | Holds `init(alarmAttributes:state:isStale:)`, the AlarmKit state mapping (iOS 26), beside the 16.2 mapping. |

These three files are gated in full on the 26.4 leg (job 3, iPhone 17), which runs T-AK-1…3 and the 26-only mapping
tests; every other file of the two modules is gated on every leg.

### The private rung — default builds, every leg

| File | Why |
|---|---|
| `Sources/ZTronLiveActivities/Rungs/PrivateClockRung.swift` | Compiled only with `ZTRON_PRIVATE_ALARMS=1` (§3.1, §7.6): a default build holds no code from it. |
| `Sources/ZTronLiveActivities/Rungs/PrivateClockState.swift` | The same flag (Appendix C-26). |

T-PRV-2/3 exercise the rung against a fake runtime in the flagged leg (`sim-private`, Appendix C-27).

## Commands

After `xcodebuild … -enableCodeCoverage YES -derivedDataPath "$PKG"` (package scheme) and
`xcodebuild … -enableCodeCoverage YES -derivedDataPath "$HOST"` (test host) on one simulator:

```bash
# Legs below 26 (job 2: iPhone 16 and iPhone SE (3rd generation) on 18.2)
scripts/coverage-gate.sh ZTronLiveActivitiesActivity 97.5 90 'ZTronLiveActivitiesActivity/(ZTronAlarmMetadata|ActivitySnapshot)\.swift$' --derived-data "$PKG" --derived-data "$HOST"
scripts/coverage-gate.sh ZTronLiveActivitiesWidget 90 80 'ZTronLiveActivitiesWidget/(TimerActivityWidget|AlarmKitActivityWidget|Regions|Snapshotting)\.swift$' --total --derived-data "$PKG" --derived-data "$HOST"
scripts/coverage-gate.sh ZTronLiveActivities 90 80 'ZTronLiveActivities/Rungs/(AlarmKitRung|PrivateClockRung|PrivateClockState)\.swift$' --total --derived-data "$PKG" --derived-data "$HOST"
# The 26.4 leg (job 3: iPhone 17)
scripts/coverage-gate.sh ZTronLiveActivitiesActivity 97.5 90 --derived-data "$PKG" --derived-data "$HOST"
scripts/coverage-gate.sh ZTronLiveActivitiesWidget 90 80 'ZTronLiveActivitiesWidget/(TimerActivityWidget|AlarmKitActivityWidget|Regions|Snapshotting)\.swift$' --total --derived-data "$PKG" --derived-data "$HOST"
scripts/coverage-gate.sh ZTronLiveActivities 90 80 'ZTronLiveActivities/Rungs/(PrivateClockRung|PrivateClockState)\.swift$' --total --derived-data "$PKG" --derived-data "$HOST"
```

## Measured at P9 (2026-12-13, Xcode 26.4.1, lines / regions)

| Leg | Activity (per file 97.5 / 90) | Widget (total 90 / 80) | App module (total 90 / 80) |
|---|---|---|---|
| iPhone 16, 18.2 | 99.3 / 93.4, every file passes | 93.7 / 93.4 | 94.4 / 87.9 |
| iPhone SE (3rd generation), 18.2 | 99.3 / 93.4, every file passes | 93.7 / 93.4 | 94.4 / 87.9 |
| iPhone 17, 26.4.1 | 99.5 / 95.3, every file passes | 93.7 / 93.4 | 94.8 / 89.3 |

Most of what stays uncovered inside the gated files is code no simulator test can reach: the below-16.2 fallbacks of
`ActivityKitPresenter`; the device-only paths of the probes (`SilentModeProbe` classifying a real measurement,
`FocusProbe` once authorized, which needs the Communication Notifications entitlement); the other OS version's branch
of `SystemClockBackend`'s dispatch; `NotificationDelegate.userNotificationCenter(_:didReceive:)` and the one-line
`AlarmCenter.handle(_:)` it calls (`UNNotificationResponse` has no public initialiser; `handle(action:on:)` carries the
logic and is tested); the missing-resource and unplayable branches of the bundled sounds (`KeepAlive`, `AudioRinger`);
`ArtworkStore`'s CoreGraphics failures that cannot happen with a valid image. The rest is reachable but left to the
margin of the total gates, for example the `.alarm(_:isActive:)` modifier's own cancel and failure branches, which only
a SwiftUI host drives (the binding's transitions themselves are `AlarmBindingDriver`, covered in full).
