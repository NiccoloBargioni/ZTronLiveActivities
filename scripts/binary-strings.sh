#!/usr/bin/env bash
# SPEC §12.2 job 8 / T-PRV-1. Builds the default products for the iOS simulator and fails if any object file carries
# private-API text; then builds once more with ZTRON_PRIVATE_ALARMS=1 and asserts the text does occur, so the gate is
# known to be looking at the right binaries. P0 wires the skeleton; P8 runs it both ways in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
pattern='MobileTimer|MTAlarm|mobiletimerd'
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
triple="arm64-apple-ios15.0-simulator"

count_hits() { # $1 = build directory
    find "$1" -type f \( -name '*.o' -o -name '*.swiftmodule' \) -path '*ZTronLiveActivities*' -print0 2>/dev/null \
        | xargs -0 strings 2>/dev/null | { grep -cE "$pattern" || true; }
}

echo "binary-strings: default build"
swift build -j 3 --sdk "$sdk" -Xswiftc -target -Xswiftc "$triple" --build-path .build/binary-strings-default >/dev/null
default_hits="$(count_hits .build/binary-strings-default)"
echo "binary-strings: private build"
ZTRON_PRIVATE_ALARMS=1 swift build -j 3 --sdk "$sdk" -Xswiftc -target -Xswiftc "$triple" --build-path .build/binary-strings-private >/dev/null
private_hits="$(count_hits .build/binary-strings-private)"

status=0
if [ "$default_hits" -ne 0 ]; then echo "binary-strings: default build carries private API text ($default_hits hits)" >&2; status=1; fi
if [ "$private_hits" -eq 0 ]; then echo "binary-strings: private build carries no private API text; the gate is not looking at the rung" >&2; status=1; fi
[ $status -eq 0 ] && echo "binary-strings: clean (default $default_hits, private $private_hits)"
exit $status
