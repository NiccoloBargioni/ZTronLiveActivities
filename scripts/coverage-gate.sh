#!/usr/bin/env bash
# Host coverage gate (SPEC §12.2 job 1, §13). Run after `swift test --enable-code-coverage`.
# usage: scripts/coverage-gate.sh <Target> <min-line-%> <min-region-%> [ignore-filename-regex] [--total]
# Every file must reach both minimums, or with --total only the target's total (P9: coverage-exclusions.md).
# Swift emits no llvm-cov branch records, so region coverage is the branch proxy (same rule as ZTronPopoverKit).
set -euo pipefail
cd "$(dirname "$0")/.."
total_only=0; args=()
for arg in "$@"; do if [ "$arg" = --total ]; then total_only=1; else args+=("$arg"); fi; done
target="${args[0]}"; min_lines="${args[1]}"; min_regions="${args[2]}"; ignore="${args[3]:-}"
profdata="$(dirname "$(swift test --show-codecov-path)")/default.profdata"
bundle="$(find .build/debug/ -maxdepth 1 -name '*.xctest' | head -1)"
binary="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
args=(export "$binary" -instr-profile "$profdata" -summary-only)
if [ -n "$ignore" ]; then args+=(-ignore-filename-regex "$ignore"); fi
if ! report="$(xcrun llvm-cov "${args[@]}" "Sources/$target")"; then
    echo "coverage-gate: no coverage data; run swift test --enable-code-coverage first" >&2
    exit 2
fi
printf '%s' "$report" | python3 -c '
import json, sys
min_lines, min_regions, target = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
total_only = sys.argv[4] == "1"
data = json.load(sys.stdin)["data"][0]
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
