#if os(iOS)
import CoreGraphics
import Testing

/// A two-tone sRGB bitmap of the given size, drawn with CoreGraphics (no UIKit in tests either, SPEC §2.1).
enum TestImage {
    static func make(width: Int, height: Int) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                                 | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setFillColor(red: 0.9, green: 0.45, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        return try #require(context.makeImage())
    }
}
#endif
