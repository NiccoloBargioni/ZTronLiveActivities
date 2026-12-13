import Foundation
import Testing

/// SPEC §11 measurement: `ContinuousClock` around the call, in milliseconds, median of `runs` after `warmup` discarded
/// runs. The `DispatchTime` branches exist for the test targets' macOS 12 / iOS 15 floor, which has no `ContinuousClock`;
/// every runtime the budgets run on takes the clock.
enum Measure {
    static func milliseconds(_ body: () throws -> Void) rethrows -> Double {
        if #available(macOS 13.0, iOS 16.0, *) {
            return try inMilliseconds(ContinuousClock().measure(body))
        }
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    static func milliseconds(_ body: () async throws -> Void) async rethrows -> Double {
        if #available(macOS 13.0, iOS 16.0, *) {
            return try await inMilliseconds(ContinuousClock().measure(body))
        }
        let start = DispatchTime.now().uptimeNanoseconds
        try await body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    @available(macOS 13.0, iOS 16.0, *)
    static func inMilliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1_000 + Double(attoseconds) / 1e15
    }

    /// `warmup` runs are discarded, then the median of `runs` measurements is returned.
    static func median(runs: Int = 5, warmup: Int = 1, _ body: (Int) throws -> Double) rethrows -> Double {
        var samples: [Double] = []
        for run in 0 ..< warmup + runs {
            let sample = try body(run)
            if run >= warmup { samples.append(sample) }
        }
        return median(samples)
    }

    static func median(runs: Int = 5, warmup: Int = 1, _ body: (Int) async throws -> Double) async rethrows -> Double {
        var samples: [Double] = []
        for run in 0 ..< warmup + runs {
            let sample = try await body(run)
            if run >= warmup { samples.append(sample) }
        }
        return median(samples)
    }

    static func median(_ samples: [Double]) -> Double {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted[sorted.count / 2]
    }

    /// Whether this is an optimised build: the §11 budgets assert only in release (`swift test -c release`), the debug
    /// run of the same suite prints the medians and stays green (SPEC §13.2 P9).
    static var asserts: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }
}

/// Records a §11 budget: the median is always printed (`T-PRF-n … median … budget …`); in a release build it must be
/// within `limit`, in a debug build it is recorded only.
func budget(_ test: String, median: Double, limit: Double, sourceLocation: SourceLocation = #_sourceLocation) {
    let mode = Measure.asserts ? "release" : "debug"
    print(String(format: "%@: median %.3f ms (budget %.1f ms, %@)", test, median, limit, mode))
    if Measure.asserts {
        #expect(median <= limit, "\(test): \(median) ms exceeds the \(limit) ms budget", sourceLocation: sourceLocation)
    }
}
