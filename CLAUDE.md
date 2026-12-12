# ZTronLiveActivities
Spec: SPEC.md is the single source of truth. Read §1–§6 + the active phase row (§13.2) and the sections that row names.
Never fetch the web: platform facts are in §2.3. API (§4.2, §5, §6.2, §8, §9) and tree (§3.2) are frozen; deviations and probe results go to Appendix C only.
Cheap loop: swift test --filter ZTronLiveActivitiesCoreTests. Simulator from G4 (iPhone 16 + iPhone SE 3rd gen on 18.2, iPhone 17 on 26.4). -j 3 max.
Bans (CI grep): UIKit, Combine, AnyView, ObservableObject, @Observable, @Published, @StateObject, @ObservedObject, @EnvironmentObject,
UIApplication/UIScreen/UIDevice/UIWindow, fatalError, try!, as!, @_exported, the Timer API / asyncAfter / Task.sleep outside
Probes/SystemTimeSource.swift, private API text outside Rungs/PrivateClockRung.swift (#if ZTRON_PRIVATE_ALARMS) — in Sources/, Tests/, Examples/.
schedule/cancel/stop/activate never prompt. Only requestAuthorization() prompts.
Commit per green gate: "P<n>: G<n> green". Three failed gate attempts → take the frozen rung (G6 sound A2/default, G8 rung unavailable) or write BLOCKERS.md and stop the phase.
