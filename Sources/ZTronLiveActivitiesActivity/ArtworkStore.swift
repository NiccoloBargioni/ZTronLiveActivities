#if os(iOS)
import CoreGraphics
import Foundation

/// `Artwork/<name>.png` in the App Group container, written by the app and read by the widget (SPEC §6.2, §8.1). P5.
package struct ArtworkStore: Hashable, Sendable {
    /// The longest side of a stored image.
    package static let maximumPixels = 512

    package let appGroupURL: URL

    package init(appGroupURL: URL) { self.appGroupURL = appGroupURL }

    /// The file for `name`.
    package func url(for name: String) -> URL {
        appGroupURL.appendingPathComponent("Artwork", isDirectory: true).appendingPathComponent("\(name).png")
    }
}
#endif
