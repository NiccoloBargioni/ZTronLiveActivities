import Foundation

/// A non-negative length of time in seconds (SPEC §4.2).
///
/// Negative or non-finite inputs are sanitised to zero (I-1), so every `Span` is safe to add to a `Date`.
public struct Span: Hashable, Sendable, Codable, Comparable, AdditiveArithmetic {
    /// The length in seconds: finite and at least zero.
    public let seconds: TimeInterval

    init(_ seconds: TimeInterval) {
        self.seconds = seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// Decodes a bare number of seconds through the same sanitising as the constructors (I-1 holds for restored values).
    public init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(TimeInterval.self))
    }

    /// Encodes the span as a bare number of seconds.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(seconds)
    }

    /// `s` seconds.
    public static func seconds(_ s: TimeInterval) -> Span { Span(s) }

    /// `m` minutes.
    public static func minutes(_ m: Double) -> Span { Span(m * 60) }

    /// `h` hours.
    public static func hours(_ h: Double) -> Span { Span(h * 3_600) }

    /// The empty span.
    public static let zero = Span(0)

    /// Orders spans by `seconds`.
    public static func < (lhs: Span, rhs: Span) -> Bool { lhs.seconds < rhs.seconds }

    /// The sum of both lengths, sanitised like every span (I-1).
    public static func + (lhs: Span, rhs: Span) -> Span { Span(lhs.seconds + rhs.seconds) }

    /// Subtraction clamps at zero: a span never goes negative.
    public static func - (lhs: Span, rhs: Span) -> Span { Span(lhs.seconds - rhs.seconds) }
}
