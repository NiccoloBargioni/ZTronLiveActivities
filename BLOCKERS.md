# BLOCKERS — P10 (gate G10)

G10 (SPEC §13.2) is "CI fully green; §14 all ✓". Every job that can run on this machine is green on the final tree
(SPEC Appendix C-30, local results). One §14 item cannot be verified here, so P10 stops without the
"P10: G10 green" commit (CLAUDE.md: write BLOCKERS.md and stop the phase).

## 1. Zero warnings on the Swift 6.0 toolchain (§2.2, §14, CI job `toolchain-6-0`)

- This Mac has only Xcode 26.4.1 (Swift 6.3.1). No Swift 6.0 toolchain (Xcode 16.0) is installed, and §13.1 rule 8
  allows xcodegen as the only tool install.
- The repository has no git remote, so GitHub Actions cannot run `toolchain-6-0`. Every other job was run locally
  (Appendix C-29 (i), C-30).
- Partial evidence only, not a 6.0 build: the newest toolchain builds the package for the host and the iOS simulator
  with zero warnings, and a static scan of `Sources/` and `Examples/` found no syntax newer than Swift 6.0.

To unblock, either:

- push to a GitHub repository: `toolchain-6-0` selects Xcode 16.0 (else the oldest Xcode 16, with a warning) on
  `macos-15`; or
- on a Mac with Xcode 16.0, run from the repository root:

  ```bash
  swift build -j 3 -Xswiftc -warnings-as-errors
  ```

  ```bash
  swift build -j 3 --target ZTronLiveActivitiesCore -Xswiftc -warnings-as-errors --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --triple arm64-apple-ios-simulator
  ```

Then tick §14's toolchain item, delete this file and commit "P10: G10 green".

## Recorded, not blocking

- Device-only rows (E-1 thresholds, E-2 / A1, E-3, E-4, T-PRF-8) wait for the author's devices
  (`Documentation/probes.md`); earlier gates took their frozen rungs.
- Engine known gaps left open at P10 are listed in Appendix C-30.
