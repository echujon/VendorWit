import CoreGraphics
import Foundation

/// A 1-bit image in the printer's native raster layout:
/// row-major, 8 pixels per byte, most significant bit = leftmost pixel, 1 = black (burned) dot.
nonisolated struct MonochromeBitmap: Equatable, Sendable {
    /// Width in dots. Always a multiple of 8.
    let width: Int
    let height: Int
    private(set) var bytes: [UInt8]

    var bytesPerRow: Int { width / 8 }

    /// Creates an all-white bitmap. `width` is rounded up to a multiple of 8.
    init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = (width + 7) / 8 * 8
        self.height = height
        self.bytes = Array(repeating: 0, count: self.width / 8 * height)
    }

    subscript(x: Int, y: Int) -> Bool {
        get {
            bytes[y * bytesPerRow + x / 8] & (0x80 >> UInt8(x % 8)) != 0
        }
        set {
            let index = y * bytesPerRow + x / 8
            let mask: UInt8 = 0x80 >> UInt8(x % 8)
            if newValue { bytes[index] |= mask } else { bytes[index] &= ~mask }
        }
    }

    /// Renders the bitmap as a grayscale image, e.g. for an on-screen preview.
    func cgImage() -> CGImage? {
        var pixels = [UInt8](repeating: 0xFF, count: width * height)
        for y in 0..<height {
            for x in 0..<width where self[x, y] {
                pixels[y * width + x] = 0x00
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
