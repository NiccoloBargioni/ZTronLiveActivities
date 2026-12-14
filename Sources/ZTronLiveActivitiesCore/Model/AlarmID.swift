import CryptoKit
import Foundation

/// The identity of an alarm: a host-chosen string, or a fresh UUID string (SPEC §4.1).
///
/// Every system object the package creates for an alarm derives its identifier from this value: the notification
/// request identifiers (`ztron.<id>.<occurrence>.<burst>`), the AlarmKit id (`alarmKitUUID`), the Live Activity
/// attributes and the registry key. Re-scheduling an id that is already scheduled replaces the alarm.
public struct AlarmID: Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The maximum size of `rawValue` in UTF-8 bytes (I-1).
    package static let maximumBytes = 128

    /// The identifier text: never empty, at most 128 UTF-8 bytes (I-1).
    public let rawValue: String

    /// Wraps `rawValue`, truncated to 128 UTF-8 bytes on a scalar boundary. An empty string becomes a fresh UUID.
    public init(_ rawValue: String) {
        if rawValue.isEmpty {
            self.rawValue = UUID().uuidString
            return
        }
        var bytes = 0
        var kept = String.UnicodeScalarView()
        for scalar in rawValue.unicodeScalars {
            let width = scalar.utf8.count
            if bytes + width > Self.maximumBytes { break }
            bytes += width
            kept.append(scalar)
        }
        self.rawValue = String(kept)
    }

    /// `"pasta"` as an `AlarmID`.
    public init(stringLiteral value: String) { self.init(value) }

    /// Decodes the identifier from its string form, applying the same sanitising as `init(_:)`.
    public init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    /// Encodes the identifier as its string form.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// A new identifier nobody else holds: a UUID string.
    public static func unique() -> AlarmID { AlarmID(UUID().uuidString) }

    /// The identifier text, `rawValue`.
    public var description: String { rawValue }

    /// The AlarmKit alarm id for this alarm (SPEC §4.1): the first 16 bytes of SHA-256 over `rawValue`, with the
    /// version nibble set to 8 and the variant bits to 10, so the mapping is deterministic (R-23) and the registry can
    /// match `AlarmManager.alarms` back to alarm ids.
    public var alarmKitUUID: UUID {
        var bytes = Array(SHA256.hash(data: Data(rawValue.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
