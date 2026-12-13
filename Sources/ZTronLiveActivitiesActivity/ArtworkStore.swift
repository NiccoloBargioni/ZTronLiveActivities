#if os(iOS)
import CoreGraphics
import Foundation
import ImageIO
import ZTronLiveActivitiesCore

/// `Artwork/<name>.png` in the App Group container, written by the app and read by the widget (SPEC §6.2, §8.1, R-28).
/// Writes go through CoreGraphics and ImageIO (no UIKit); reads decode a thumbnail with a pixel cap.
package struct ArtworkStore: Hashable, Sendable {
    /// The longest side of a stored image.
    package static let maximumPixels = 512
    /// The Info.plist key naming the App Group, in the app and in the extension (Appendix D steps 2 and 4).
    package static let appGroupKey = "ZTronLiveActivitiesAppGroup"

    /// The store of the running process, resolved once from its own `Info.plist`: the widget extension knows the group
    /// only through that key (`ArtworkStore.main` is what `ActivitySnapshot.artwork` reads). `nil` without a group.
    package static let main = resolve(Bundle.main.infoDictionary)

    /// The store an `Info.plist` dictionary names through `appGroupKey`, in the container `container` gives for the
    /// group (the system's lookup unless a test passes its own); `nil` without the key or without a container.
    package static func resolve(_ info: [String: Any]?, container: (String) -> URL? = {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }) -> ArtworkStore? {
        guard let group = info?[appGroupKey] as? String, let url = container(group) else { return nil }
        return ArtworkStore(appGroupURL: url)
    }

    package let appGroupURL: URL

    package init(appGroupURL: URL) { self.appGroupURL = appGroupURL }

    package var directory: URL { appGroupURL.appendingPathComponent("Artwork", isDirectory: true) }

    /// The file for `name`.
    package func url(for name: String) -> URL { directory.appendingPathComponent("\(name).png") }

    /// A name as `Alarm.artwork(_:)` keeps it: clipped to `Alarm.artworkNameLimit`; `nil` when empty or holding a `/`.
    package static func validName(_ name: String) -> String? {
        let clipped = name.count <= Alarm.artworkNameLimit ? name : String(name.prefix(Alarm.artworkNameLimit))
        guard !clipped.isEmpty, !clipped.contains("/") else { return nil }
        return clipped
    }

    /// Scales `image` so its longest side is at most 512 px, writes it as PNG to `Artwork/<name>.png` (creating the
    /// folder), atomically through a temporary file and `rename`. Throws `AlarmError.backend` on a bad name or a
    /// failing step.
    package func write(_ image: CGImage, named name: String) throws {
        guard let name = Self.validName(name) else { throw AlarmError.backend("artwork name is empty or contains '/'") }
        let scaled = try Self.scaled(image, longestSide: Self.maximumPixels)
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw AlarmError.backend("artwork folder: \(error.localizedDescription)")
        }
        let destination = url(for: name)
        let temporary = directory.appendingPathComponent(".\(name).\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: temporary) }
        guard let sink = CGImageDestinationCreateWithURL(temporary as CFURL, "public.png" as CFString, 1, nil) else {
            throw AlarmError.backend("artwork destination could not be created")
        }
        CGImageDestinationAddImage(sink, scaled, nil)
        guard CGImageDestinationFinalize(sink) else { throw AlarmError.backend("artwork PNG could not be written") }
        guard rename(temporary.path, destination.path) == 0 else {
            throw AlarmError.backend("artwork could not be moved into place (errno \(errno))")
        }
    }

    /// The stored image, decoded with its longest side at most `maxPixels`; `nil` for a missing file or a bad name.
    package func image(named name: String, maxPixels: Int) -> CGImage? {
        guard let name = Self.validName(name), let source = CGImageSourceCreateWithURL(url(for: name) as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixels, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// `image` drawn into an sRGB bitmap whose longest side is `longestSide` at most; an image already within the cap
    /// is returned as is.
    static func scaled(_ image: CGImage, longestSide: Int) throws -> CGImage {
        // A `CGImage` is never empty: CoreGraphics creates none with a zero width or height.
        let width = image.width
        let height = image.height
        let longest = max(width, height)
        guard longest > longestSide else { return image }
        let factor = Double(longestSide) / Double(longest)
        let target = (width: max(Int((Double(width) * factor).rounded()), 1),
                      height: max(Int((Double(height) * factor).rounded()), 1))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: target.width, height: target.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                          | CGBitmapInfo.byteOrder32Big.rawValue) else {
            throw AlarmError.backend("artwork bitmap could not be created")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        guard let result = context.makeImage() else { throw AlarmError.backend("artwork could not be scaled") }
        return result
    }
}
#endif
