#!/usr/bin/env bash
# SPEC §2.1 / §12.2 job 6. Banned names must not appear in library sources, comments included; a second pass covers
# the bans SPEC §2.1 extends to every target. The Timer check targets API spellings, not the word "Timer"
# (TimerActivityAttributes and ZTronTimerActivity are legal names).
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
lib=(Sources/ZTronLiveActivitiesCore Sources/ZTronLiveActivitiesActivity Sources/ZTronLiveActivitiesWidget Sources/ZTronLiveActivities)

banned='import UIKit|import Combine|import Observation|AnyView|AnyPublisher|AnySequence|AnyHashable|ObservableObject'
banned+='|@Observable|@Published|@StateObject|@ObservedObject|@EnvironmentObject|UIWindow|UIScreen|UIDevice|UIApplication'
banned+='|MPVolumeView|fatalError|try!|as!|@_exported|@_spi|@inline\(__always\)'
banned+='|Timer\.scheduledTimer|Timer\.publish|Timer\(timeInterval|asyncAfter|usleep\('
if grep -rnE "$banned" "${lib[@]}"; then
    echo "ban-grep: banned name in library sources (SPEC §2.1)" >&2
    status=1
fi

# Task.sleep lives only in the system time source (SPEC §2.1, §5.6).
if grep -rn "Task.sleep" "${lib[@]}" | grep -v "Sources/ZTronLiveActivities/Probes/SystemTimeSource.swift"; then
    echo "ban-grep: Task.sleep outside SystemTimeSource.swift (SPEC §2.1)" >&2
    status=1
fi

# No existential in a public signature (SPEC §1); two files are allowed to carry Apple's own existentials.
scan=("${lib[@]}"); [ -d Examples ] && scan+=(Examples)
if grep -rnE '^[[:space:]]*(public|open) .*(: any |\(any |\[any )' "${scan[@]}" \
    | grep -v 'Rungs/AlarmKitRung.swift' | grep -v 'Examples/DemoApp/HostIntents.swift'; then
    echo "ban-grep: existential in a public signature (SPEC §1)" >&2
    status=1
fi

# Private API text only inside the private rung (SPEC §2.1, §7.6).
if grep -rnE 'MobileTimer|MTAlarm|mobiletimerd|dlopen|NSClassFromString|NSSelectorFromString|objc_msgSend|performSelector' "${lib[@]}" \
    | grep -v 'Rungs/PrivateClockRung.swift'; then
    echo "ban-grep: private API text outside PrivateClockRung.swift (SPEC §2.1)" >&2
    status=1
fi

others=()
for dir in Tests Examples TestHost; do [ -d "$dir" ] && others+=("$dir"); done
if [ ${#others[@]} -gt 0 ] && grep -rnE "import UIKit|import Combine|AnyView|ObservableObject|@Published|@Observable" "${others[@]}"; then
    echo "ban-grep: UIKit, Combine or AnyView outside the library (SPEC §2.1)" >&2
    status=1
fi
[ $status -eq 0 ] && echo "ban-grep: clean"
exit $status
