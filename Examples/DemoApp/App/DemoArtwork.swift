import CoreGraphics
import ZTronLiveActivities

/// The demo's artwork, drawn with CoreGraphics (no UIKit, SPEC §2.1) and stored once with `storeArtwork(_:named:)` in
/// the App Group's `Artwork/` folder, where the widget extension reads it by the name `Alarm.artwork(_:)` carries
/// (R-28). Without a usable App Group the call throws `.backend` and the Live Activity shows no artwork.
enum DemoArtwork {
    static let name = "pasta"

    /// Stores the artwork and says what happened.
    static func store(in center: AlarmCenter = .system) -> String {
        guard let image = draw() else { return "artwork: could not be drawn" }
        do {
            try center.storeArtwork(image, named: name)
            return "artwork: stored as \"\(name)\""
        } catch {
            return "artwork: \(error)"
        }
    }

    /// A 256 × 256 plate: an orange square with a pale yellow disc.
    static func draw(side: Int = 256) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(red: 0.96, green: 0.52, blue: 0.13, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(red: 1, green: 0.88, blue: 0.47, alpha: 1)
        context.fillEllipse(in: CGRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2))
        return context.makeImage()
    }
}
