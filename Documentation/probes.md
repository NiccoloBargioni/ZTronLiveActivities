# Device probes (SPEC Appendix E)

Results recorded here and summarised in SPEC Appendix C. The harness is the xcodegen test host
(`TestHost/project.yml`, Appendix C-12): generate it with `xcodegen generate --spec TestHost/project.yml`, open
`TestHost/ZTronTestHost.xcodeproj`, select the `ZTronTestHost` scheme, set your team on the app target for a device
build, and pass the launch arguments below through Product → Scheme → Edit Scheme → Run → Arguments (or
`xcrun simctl launch <udid> com.ztron.liveactivities.testhost <arguments>` on a simulator). The app shows its log on
screen; every line below quotes that log.

## E-2 AlarmKit custom sound placement (G6)

What is probed: whether AlarmKit plays a custom sound named through `.named("ztron-<digest>.caf")` when the file is in
the app container's `Library/Sounds` (placement A1, SPEC §4.4 row A), with and without the `.caf` extension (F-18).
The rung reads the frozen constant `AlarmKitRung.librarySoundsHonoured` (`false` until this probe says otherwise); the
test host forces the A1 placement through the rung's package-level override regardless of that constant.

Procedure, once per row:

1. Grant both permissions once: launch with `--request-authorization`, allow notifications, then allow alarms. The log
   ends with `authorization: authorized alarms: authorized`.
2. Launch with `--alarmkit-probe 15` (add `--without-extension` for the second row). The log shows
   `e2-probe: scheduled alarmKit`, `probe: asset ztron-<digest>.caf in Library/Sounds true rung alarmKit` and
   `probe: configuration AlarmKit id <uuid> countdown 15.0 s sound named("ztron-<digest>.caf")` (or without `.caf`).
   If the rung line says `scheduled notification`, AlarmKit was not granted or the OS is below 26: stop.
3. Lock the device within the 15 s. The sound is a 660/880 Hz two-tone sine (0.4 s + 0.1 s silence + 0.4 s, three times,
   2.7 s), unlike any system tone.
4. Listen when the alarm fires: the sine (`A1 = yes`) or the default alarm tone (`A1 = no`). Stop the alarm.
5. For the A2 row, schedule from the app's own bundle instead: in a hosted run, T-AK-2 schedules
   `.bundled("testhost-chime.caf")` as `.named("testhost-chime.caf")`; on a device use the same alarm through the demo
   app (P10) and listen for the package's 2 s chime.

| Row | Build | Name passed | Device, iOS | What played | A1 |
|---|---|---|---|---|---|
| Library/Sounds, with `.caf` | | `ztron-<digest>.caf` | | | |
| Library/Sounds, without extension | | `ztron-<digest>` | | | |
| A2 bundled `testhost-chime.caf` | | `testhost-chime.caf` | | | |

Simulator record (2026-12-13, iPhone 17, iOS 26.4.1, Xcode 26.4.1; no audio can be heard, the system log is the
evidence): `schedule` accepted both names; the alert fired on time with the engine's `fired 1` / `ringing 1`;
SpringBoard's tone player logged the file it resolved for the `.caf` row —
`External sound url: <container>/Library/Sounds/ztron-fcad0227dd2262b7.caf`, `TLAlertConfiguration type = alarm;
externalToneFileURL = file://…/Library/Sounds/ztron-fcad0227dd2262b7.caf; maximumDuration = 900; shouldRepeat = YES;
shouldIgnoreRingerSwitch = YES`, `_canPlayToneAsset … Can play!`, `Successfully bypassed ringer switch policy
(AVAudioSessionCategoryAlarm)`. For the row without the extension (`--without-extension`, `.named("ztron-<digest>")`)
the same subsystem logged `External sound url: nil` and no external tone was loaded: the simulator resolves the name
only with its `.caf` extension (F-18). Appendix C-19 records `A1 = pending device check` with the simulator reading
`yes (with .caf) / no (without)`; `librarySoundsHonoured` stays `false` (A2/default rule) until the device rows above
are filled.

## E-4 Break-through confirmation (G6 rung A; G7 rungs D and E)

What is probed: with Silent Mode on (ring/silent switch or Action Button) and a Focus active (Do Not Disturb), rung A
rings; rung D shows the time-sensitive banner without sound; rung E rings while the app is foreground; the audibility
callback reports `.on` / `.active` (G7).

Procedure for rung A (G6):

1. Grant both permissions (E-2 step 1). Turn Silent Mode on and enable Do Not Disturb.
2. Launch with `--alarmkit-probe 15`, lock the device, wait for the alarm.
3. Record whether it rang audibly and whether the full-screen alarm UI appeared over Do Not Disturb. Stop the alarm.

Procedure for rung D (G7): launch with `--schedule 15` (a chime-grade countdown on rung D), lock, wait; record whether
a banner appeared without sound. Procedure for rung E (G7): schedule the same with the app foreground; record whether
the in-process ring was audible through Silent Mode.

| Row | Build | Device, iOS | Silent Mode | Focus | Rang | UI shown | Notes |
|---|---|---|---|---|---|---|---|
| Rung A (AlarmKit) | | | on | DND | | | |
| Rung D (time-sensitive) | | | on | DND | | | |
| Rung E (in process, foreground) | | | on | DND | | | |
| `onAudibilityChange` reported | | | on | DND | | | |

## E-1 Silent-mode thresholds (G7)

What is probed: the wall time `AudioServicesPlaySystemSoundWithCompletion` takes to complete the package's 0.5 s
silent system sound (`ztron-probe-silent.caf`), measured with `DispatchTime` from the play call to the completion
callback (`SilentModeProbe.measure()`, SPEC §7.5, F-16). A muted ringer completes the sound at once; an unmuted one
plays it through. The §7.5 rule: ≤ 100 ms ⇒ Silent Mode `.on`, ≥ 350 ms ⇒ `.off`, otherwise `.unknown`
(`SilentModeProbe.onThreshold` / `offThreshold`, frozen defaults 100 ms / 350 ms pending this measurement,
Appendix C-23). The probe plays only when its preconditions hold — not on the simulator, the ringer neither ringing
nor keeping alive, no audio session of ours held — and answers `.unknown` without playing otherwise
(`SilentModeProbe.blocker()` names the one that stopped it).

Procedure, two devices (one with the ring/silent switch, one with the Action Button; iPhones without a switch expose
the same Silent Mode through the Action Button, §7.5), app foreground, nothing playing:

1. Build the test host for the device (team set on the app target), muted: launch with `--silent-probe 20`. The log
   line reads `silent-probe: blocker none runs 20 min <a> median <b> max <c> ms thresholds 100.0/350.0 probe() <answer>`.
   Copy min/median/max into the "muted" row.
2. Unmute, launch again with `--silent-probe 20`; copy into the "unmuted" row.
3. Repeat both on the second device.

Acceptance rule (Appendix E-1): the thresholds must separate the two populations with a margin of at least 100 ms —
every muted completion ≤ 100 ms and every unmuted completion ≥ 350 ms, with `max(muted) + 100 ms ≤ min(unmuted)`.
Then the defaults stand and Appendix C-23 is amended with the numbers. If the populations overlap or the margin is
smaller, the probe is reconfigured to return `.unknown` (Appendix C records the measurement) and the thresholds may
only move inside the measured gap. T-PRF-8 (§11) additionally bounds the unmuted completion at 700 ms.

| Device, iOS | Switch / Action Button | Ringer | Runs | min ms | median ms | max ms | `probe()` |
|---|---|---|---|---|---|---|---|
| | switch | muted | 20 | | | | |
| | switch | unmuted | 20 | | | | |
| | Action Button | muted | 20 | | | | |
| | Action Button | unmuted | 20 | | | | |

### T-PRF-8 Silent-mode probe wall time (SPEC §11, P9; device only)

What is measured: the wall time of one unmuted probe — `AudioServicesPlaySystemSoundWithCompletion` of the 0.5 s
silent sound to its completion, `SilentModeProbe.measure()` — which §11 bounds at **700 ms** (the sound's own 500 ms
plus the system sound player's start-up). Only a device gives the number: on the simulator `probe()` never plays (E-1
above), and `measure()` — which does complete there (`ProbeTests.measuringCompletesOnTheSimulator`) — times the Mac's
audio path, not a device's system sound player. The row is blank until the author's device run; the other §11 budgets
were asserted at P9 (Appendix C-29).

Procedure (the E-1 harness): device, app foreground, ringer **unmuted**, nothing playing; launch the test host with
`--silent-probe 6`. The harness logs `silent-probe: blocker none runs 6 min … median … max … ms …` (over all six runs,
the E-1 statistics) and then `silent-probe runs ms: r1 r2 r3 r4 r5 r6` in run order: `r1` is the warm-up, and the
measurement is the median of `r2 … r6` (§11: median of 5 after 1 warm-up); record it with the largest of `r2 … r6`.
Budget: median ≤ 700 ms (a budget may be loosened at most ×2 with the measurement in Appendix C).

| Device, iOS | Build | Ringer | Runs | median ms | max ms | ≤ 700 ms |
|---|---|---|---|---|---|---|
| | | unmuted | 1 + 5 | | | |

Simulator record (2026-12-13, iPhone 16 and iPhone SE (3rd generation) on iOS 18.2, iPhone 17 on iOS 26.4.1, Xcode
26.4.1): `.unknown` **by precondition** — `SIMULATOR_DEVICE_NAME` is set, so `SilentModeProbe.blocker()` is
`.simulator` and `probe()` answers `.unknown` without creating or playing a system sound (T-PRB-1,
`ProbeTests.simulatorProbeIsUnknownWithoutPlaying`, which also bounds the answer inside the sound's duration). The
composed `Audibility` on every simulator leg is `silentMode .unknown / focus .notAuthorized` (the test host declares no
`NSFocusStatusUsageDescription`), the value `ModifiersUITests` reads from `onAudibilityChange`. The simulator's raw
completion times are not a measurement of a ringer and are not recorded as one.

## E-3 Private rung (G8)

What is probed: whether the Clock's private framework can be driven from a sideloaded build on iOS ≤ 16.4 (SPEC §7.6,
F-19): the framework loads, the two classes resolve, the §7.6 selectors resolve, and a disabled alarm titled
`ztron-probe` is added, read back through the manager and removed within 2 s. The rung is compiled only with
`ZTRON_PRIVATE_ALARMS=1` and is never eligible above 16.4 (the cutoff is the author's, frozen); the eligibility is
evaluated once per process (`PrivateClockState.evaluate()`) and its lines (`PrivateClockState.report`) are what the
rows below quote. Every selector and argument type the real runtime (`SystemPrivateClockRuntime`) tries is a guess
(F-19): the probe exists to confirm or correct them.

Procedure, device on iOS ≤ 16.4, once without and once with the entitlement:

1. Build the test host with the flag: `ZTRON_PRIVATE_ALARMS=1 xcodegen generate --spec TestHost/project.yml` is not
   enough — the flag reaches the package through the environment of the build, so run
   `ZTRON_PRIVATE_ALARMS=1 xcodebuild build -project TestHost/ZTronTestHost.xcodeproj -scheme ZTronTestHost
   -destination 'platform=iOS,name=<device>'` with your team set on the app target.
2. Without the entitlement first: install and launch; `App.init` runs `activate()`, which reads the rung and runs the
   probe. Read `PrivateClockState.report` from the app container (`xcrun devicectl` or Xcode's container download:
   the engine does not print it; a `--private-probe` launch argument that logs the report on screen is the P10 demo
   app's job) and copy its lines into the first row: `version:`, `framework:`, `classes:`, every `selector:` line, the
   `probe:` timing and the `outcome:` line.
3. Re-sign with `com.apple.private.mobiletimerd` (the entitlement F-19 names; record the exact key that worked) and
   repeat into the second row.
4. If the round trip succeeded, schedule a 2-minute alarm-grade countdown (`--schedule 120` is chime-grade: use the
   demo app's alarm-grade control, P10) and record whether the Clock alarm rang at the rounded minute with the system
   tone, whether Stop in the Clock's full-screen UI reached the engine as `.stopped(.user)` at the next foreground
   (reconciliation step 4 through `scheduledIDs()`), and whether a weekly alarm kept its recurrence after `stop`.

Selectors the runtime tries, in order (SPEC §7.6; record which resolved): `+[MTAlarmManager alloc]`, `-init`,
`-addAlarm:`, `-addAlarm:withCompletionBlock:`, `-alarms`, `-alarmsWithCompletion:`, `-removeAlarm:`,
`-dismissAlarm:`; `-[MTMutableAlarm init]`, `-setHour:` (NSInteger), `-setMinute:` (NSInteger), `-setTitle:`
(NSString), `-setEnabled:` (BOOL), `-setRepeatSchedule:` (NSUInteger bitmask, Monday = bit 0 … Sunday = bit 6,
unverified), `-alarmID` (NSUUID), `-title`. The completion-block variants are waited for at most 2 s.

| Row | Build | Device, iOS | Entitlement | Loaded | Classes | Selectors resolved | Round trip | Outcome |
|---|---|---|---|---|---|---|---|---|
| Stock signing | | | none | | | | | |
| Sideloaded with entitlement | | | | | | | | |
| Alarm rang at the rounded minute | | | | | | | | |

Local record (2026-12-13, Xcode 26.4.1): **unavailable (no device)**. No device and no iOS ≤ 16.4 simulator runtime
are installed on this machine (18.2 and 26.4.1 only), so the rung is never eligible locally: on the iPhone 16
(18.2) flagged build the real runtime reports `version: 18.2.0 (cutoff 16.4)` and `outcome: ineligible, iOS 18.2 is
above the 16.4 cutoff (§7.6, frozen); the loader was not called` without touching the framework
(`PrivateClockEligibilityTests.realRuntimeIsGatedByVersionOnThisSimulator`). The simulator cannot run the rung even
with a 16.x runtime in principle: it has no `mobiletimerd` entitlement path, so the device rows above are the only
evidence. T-PRV-2/3 run against `FakePrivateClockRuntime` (Appendix C-27); T-PRV-1 (`scripts/binary-strings.sh`)
passed both ways: default 0 hits, flagged 2.
