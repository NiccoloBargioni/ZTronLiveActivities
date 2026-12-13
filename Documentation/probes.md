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

## E-1 Silent-mode thresholds (G7) and E-3 private rung (G8)

Recorded at their gates.
