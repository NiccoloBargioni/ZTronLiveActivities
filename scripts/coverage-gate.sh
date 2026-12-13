#!/usr/bin/env bash
# Coverage gate (SPEC §12.2 jobs 1, 2 and 3, §13).
#
# Host (job 1), after `swift test --enable-code-coverage`:
#   scripts/coverage-gate.sh <Target> <min-line-%> <min-region-%> [ignore-filename-regex] [--total]
# Simulator (jobs 2 and 3, P9), after `xcodebuild … -enableCodeCoverage YES` runs of the package scheme and of the test
# host on one simulator:
#   scripts/coverage-gate.sh <Target> <min-line-%> <min-region-%> [ignore-filename-regex] [--total] \
#       --derived-data <DerivedData of the package scheme> --derived-data <DerivedData of the test host>
# With `--derived-data` (repeatable) the newest `Build/ProfileData/<simulator>/Coverage.profdata` of each folder is
# merged with `llvm-profdata merge` (Xcode keeps one per simulator it ever tested; older ones belong to other builds), and
# every instrumented Mach-O under `Build/Products/*-iphonesimulator` (test bundles, the host app and its debug dylib, the
# package frameworks Xcode builds for a hosted test) is handed to `llvm-cov export`, so the hosted run (where the app
# module's rungs execute) and the package-scheme run count together (Appendix C-29).
# Every file must reach both minimums, or with --total only the target's total (exclusions: coverage-exclusions.md).
# Swift emits no llvm-cov branch records, so region coverage is the branch proxy (same rule as ZTronPopoverKit).
set -euo pipefail
cd "$(dirname "$0")/.."
total_only=0; args=(); derived=()
while [ $# -gt 0 ]; do
    case "$1" in
        --total) total_only=1 ;;
        --derived-data) shift; derived+=("$1") ;;
        *) args+=("$1") ;;
    esac
    shift
done
target="${args[0]}"; min_lines="${args[1]}"; min_regions="${args[2]}"; ignore="${args[3]:-}"

objects=()
if [ ${#derived[@]} -eq 0 ]; then
    profdata="$(dirname "$(swift test --show-codecov-path)")/default.profdata"
    bundle="$(find .build/debug/ -maxdepth 1 -name '*.xctest' | head -1)"
    objects+=("$bundle/Contents/MacOS/$(basename "$bundle" .xctest)")
else
    profiles=()
    for dir in "${derived[@]}"; do
        profile=""
        while IFS= read -r -d '' candidate; do
            if [ -z "$profile" ] || [ "$candidate" -nt "$profile" ]; then profile="$candidate"; fi
        done < <(find "$dir/Build/ProfileData" -name 'Coverage.profdata' -print0 2>/dev/null)
        if [ -n "$profile" ]; then profiles+=("$profile"); echo "coverage-gate: profile $profile" >&2; fi
        while IFS= read -r -d '' file; do
            # The whole listing is read first: `grep -q` leaving early would SIGPIPE otool and, under pipefail, drop
            # the binary without a word.
            load_commands="$(otool -l "$file" 2>/dev/null || true)"
            if [[ $load_commands == *__llvm_covmap* ]]; then objects+=("$file"); fi
        done < <(find "$dir/Build/Products" -path '*-iphonesimulator/*' -type f -perm -u+x \
                    \( -path '*.xctest/*' -o -path '*.app/*' -o -path '*/PackageFrameworks/*.framework/*' \) -print0 2>/dev/null)
    done
    if [ ${#profiles[@]} -eq 0 ] || [ ${#objects[@]} -eq 0 ]; then
        echo "coverage-gate: no Coverage.profdata or no instrumented binary under ${derived[*]}; run xcodebuild test -enableCodeCoverage YES first" >&2
        exit 2
    fi
    merged="$(mktemp -d -t ztron-coverage)"
    trap 'rm -rf "$merged"' EXIT
    profdata="$merged/merged.profdata"
    xcrun llvm-profdata merge -o "$profdata" "${profiles[@]}"
fi

cov=(export "${objects[0]}")
for object in "${objects[@]:1}"; do cov+=(-object "$object"); done
cov+=(-instr-profile "$profdata" -summary-only)
if [ -n "$ignore" ]; then cov+=(-ignore-filename-regex "$ignore"); fi
if ! report="$(xcrun llvm-cov "${cov[@]}" "Sources/$target")"; then
    echo "coverage-gate: no coverage data; run the tests with coverage first" >&2
    exit 2
fi
printf '%s' "$report" | python3 -c '
import json, sys
min_lines, min_regions, target = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
total_only = sys.argv[4] == "1"
data = json.load(sys.stdin)["data"][0]
if not data["files"]:
    print(f"coverage-gate: no file of Sources/{target} in the coverage data (an instrumented binary is missing)")
    sys.exit(1)
failed = False
for f in sorted(data["files"], key=lambda f: f["filename"]):
    s = f["summary"]; name = f["filename"].split("/Sources/", 1)[-1]
    pct = lambda k: 100.0 if s[k]["count"] == 0 else 100.0 * s[k]["covered"] / s[k]["count"]
    lp, rp = pct("lines"), pct("regions")
    flag = "" if lp >= min_lines and rp >= min_regions else "   <-- below gate"
    failed |= bool(flag) and not total_only
    print(f"{name:64} lines {lp:6.2f}%  regions {rp:6.2f}%{flag}")
s = data["totals"]
print(f"{target} TOTAL lines {pct('"'"'lines'"'"'):.2f}% regions {pct('"'"'regions'"'"'):.2f}% (gate {min_lines}% / {min_regions}%)")
failed |= total_only and (pct("lines") < min_lines or pct("regions") < min_regions)
sys.exit(1 if failed else 0)
' "$min_lines" "$min_regions" "$target" "$total_only"
