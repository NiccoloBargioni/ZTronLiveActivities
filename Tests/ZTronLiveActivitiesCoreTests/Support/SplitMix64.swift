import Foundation

/// The seeded generator behind every property test of this target (SPEC §12.1): one seed constant per test target.
struct SplitMix64: RandomNumberGenerator {
    /// The target's seed.
    static let seed: UInt64 = 0x5A17_0DD5

    private var state: UInt64

    init(seed: UInt64 = SplitMix64.seed) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
