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

Simulator record (2026-12-13, iPhone 16 and iPhone SE (3rd generation) on iOS 18.2, iPhone 17 on iOS 26.4.1, Xcode
26.4.1): `.unknown` **by precondition** — `SIMULATOR_DEVICE_NAME` is set, so `SilentModeProbe.blocker()` is
`.simulator` and `probe()` answers `.unknown` without creating or playing a system sound (T-PRB-1,
`ProbeTests.simulatorProbeIsUnknownWithoutPlaying`, which also bounds the answer inside the sound's duration). The
composed `Audibility` on every simulator leg is `silentMode .unknown / focus .notAuthorized` (the test host declares no
`NSFocusStatusUsageDescription`), the value `ModifiersUITests` reads from `onAudibilityChange`. The simulator's raw
completion times are not a measurement of a ringer and are not recorded as one.

## E-3 Private rung (G8)

Recorded at its gate.
