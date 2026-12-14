#!/usr/bin/env bash
# SPEC §12.2 job 7 / T-API-1 / §14 "no extra public symbols" (P9, Appendix C-29) and "every public declaration has a
# DocC comment" (P10, Appendix C-30).
#
# Extracts the public symbol graph of the four modules with `swift-symbolgraph-extract` from a `swift build` for the iOS
# simulator (iOS 15.0 floor, the package's deployment target), renders each graph as sorted text — one line per public
# declaration, spelled as Swift declares it, so `Documentation/API/<Module>.txt` reads like SPEC §4.2, §5, §6.2,
# §8.1–§8.3 and §9 — and diffs it against the committed file. Any change fails. Core is extracted a second time from the
# host (macOS) build and must render identically. Every public declaration written in the sources must carry a doc
# comment (the renderer's `--undocumented` mode). `--update` rewrites the committed files.
#   scripts/api-surface.sh            # CI job 7: fail on any difference
#   scripts/api-surface.sh --update   # after a frozen-API amendment (Appendix C row first)
set -euo pipefail
cd "$(dirname "$0")/.."
update=0; [ "${1:-}" = --update ] && update=1
modules=(ZTronLiveActivitiesCore ZTronLiveActivitiesActivity ZTronLiveActivitiesWidget ZTronLiveActivities)
sim_sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
mac_sdk="$(xcrun --sdk macosx --show-sdk-path)"
work="$(mktemp -d -t ztron-api-surface)"
trap 'rm -rf "$work"' EXIT

echo "api-surface: building for the iOS simulator"
swift build -j 3 --sdk "$sim_sdk" --triple arm64-apple-ios-simulator >/dev/null
echo "api-surface: building for the host"
swift build -j 3 --target ZTronLiveActivitiesCore >/dev/null

render() { # $1 = module, $2 = module search path, $3 = sdk, $4 = target triple, $5 = output text
    local graphs="$work/graphs-$1-$4"
    mkdir -p "$graphs"
    xcrun swift-symbolgraph-extract -module-name "$1" -I "$2" -sdk "$3" -target "$4" -minimum-access-level public \
        -skip-synthesized-members -skip-inherited-docs -output-dir "$graphs"
    python3 scripts/api-surface-render.py "$graphs" "$1" > "$5"
    python3 scripts/api-surface-render.py --undocumented "$graphs" "$1" >&2 || undocumented=1
}

status=0
undocumented=0
# The symbol graph treats a public declaration whose name starts with `_` as internal, so no digest could show one.
if grep -rnE '(public|open)[[:space:]]+([[:alpha:]]+[[:space:]]+)*(func|var|let|struct|enum|class|actor|protocol|typealias|case)[[:space:]]+_' Sources; then
    echo "api-surface: a public declaration named with a leading underscore (invisible to the digests)" >&2; status=1
fi
for module in "${modules[@]}"; do
    render "$module" .build/arm64-apple-ios-simulator/debug/Modules "$sim_sdk" arm64-apple-ios15.0-simulator "$work/$module.txt"
    committed="Documentation/API/$module.txt"
    if [ $update -eq 1 ]; then
        cp "$work/$module.txt" "$committed"
        echo "api-surface: wrote $committed ($(wc -l < "$committed" | tr -d ' ') lines)"
    elif [ ! -f "$committed" ]; then
        echo "api-surface: $committed is missing (run with --update after an Appendix C row)" >&2; status=1
    elif ! diff -u "$committed" "$work/$module.txt"; then
        echo "api-surface: $module differs from $committed (SPEC §14: the public surface is frozen)" >&2; status=1
    fi
done

# Core, from the host build: the rendering is platform-neutral, so it must match the simulator digest exactly.
render ZTronLiveActivitiesCore .build/debug/Modules "$mac_sdk" arm64-apple-macosx12.0 "$work/ZTronLiveActivitiesCore.host.txt"
if ! diff -u "$work/ZTronLiveActivitiesCore.txt" "$work/ZTronLiveActivitiesCore.host.txt"; then
    echo "api-surface: the Core digest differs between the simulator and the host build" >&2; status=1
fi

# Checked after every render, the host one included (DocC, C-30).
if [ $undocumented -ne 0 ]; then
    echo "api-surface: public declarations without a doc comment (SPEC §2.2, §14)" >&2; status=1
fi
[ $status -eq 0 ] && echo "api-surface: clean (${#modules[@]} modules match Documentation/API)"
exit $status
