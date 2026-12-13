// swift-tools-version: 6.0
import PackageDescription

// SPEC §3.1: the private clock rung (§7.6) is compiled only when ZTRON_PRIVATE_ALARMS=1, the env-gate pattern of
// ZTronPopoverKit. Default builds contain no private API text (T-PRV-1, CI job 8).
let privateAlarms = Context.environment["ZTRON_PRIVATE_ALARMS"] == "1"

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]
var appSettings = strict
if privateAlarms { appSettings.append(.define("ZTRON_PRIVATE_ALARMS")) }
// The app module's test target sees the same flag, so T-PRV-2/3 compile against the rung's seam (Appendix C-27).
let appTestSettings = appSettings

let package = Package(
    name: "ZTronLiveActivities",
    // macOS is declared only so the host loop can compile and test ZTronLiveActivitiesCore (SPEC §2.2); it is not a
    // supported runtime. The iOS-only modules compile to empty modules on macOS (Appendix C-1).
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "ZTronLiveActivitiesCore", targets: ["ZTronLiveActivitiesCore"]),
        .library(name: "ZTronLiveActivitiesActivity", targets: ["ZTronLiveActivitiesActivity"]),
        .library(name: "ZTronLiveActivitiesWidget", targets: ["ZTronLiveActivitiesWidget"]),
        .library(name: "ZTronLiveActivities", targets: ["ZTronLiveActivities"]),
    ],
    targets: [
        .target(name: "ZTronLiveActivitiesCore", swiftSettings: strict),
        .target(
            name: "ZTronLiveActivitiesActivity",
            dependencies: ["ZTronLiveActivitiesCore"],
            swiftSettings: strict
        ),
        .target(
            name: "ZTronLiveActivitiesWidget",
            dependencies: ["ZTronLiveActivitiesCore", "ZTronLiveActivitiesActivity"],
            swiftSettings: strict
        ),
        .target(
            name: "ZTronLiveActivities",
            dependencies: ["ZTronLiveActivitiesCore", "ZTronLiveActivitiesActivity"],
            // ztron-default.caf (2 s chime) and ztron-probe-silent.caf (0.5 s silence), SPEC §3.2, §4.4, §7.5.
            // `.process` flattens them into the bundle root: a `Resources/` folder inside an iOS resource bundle makes
            // codesign reject the bundle ("bundle format unrecognized"), Appendix C-3.
            resources: [.process("Resources")],
            swiftSettings: appSettings
        ),
        .testTarget(name: "ZTronLiveActivitiesCoreTests", dependencies: ["ZTronLiveActivitiesCore"], swiftSettings: strict),
        .testTarget(name: "ZTronLiveActivitiesActivityTests", dependencies: ["ZTronLiveActivitiesActivity"], swiftSettings: strict),
        .testTarget(name: "ZTronLiveActivitiesWidgetTests", dependencies: ["ZTronLiveActivitiesWidget", "ZTronLiveActivitiesActivity"],
                    swiftSettings: strict),
        .testTarget(name: "ZTronLiveActivitiesTests", dependencies: ["ZTronLiveActivities", "ZTronLiveActivitiesActivity"],
                    swiftSettings: appTestSettings),
    ]
)
