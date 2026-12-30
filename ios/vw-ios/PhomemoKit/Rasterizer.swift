import CoreGraphics
import Foundation
import ImageIO

/// Converts arbitrary images into printer-ready 1-bit bitmaps.
nonisolated enum Rasterizer {
    enum Dithering: Sendable {
        /// Pixels darker than the threshold (0–255) become black. Best for text and line art.
        case threshold(UInt8)
        /// Error diffusion. Best for photos.
        case floydSteinberg
    }

    /// Scales `image` to fit inside a `widthDots` × `heightDots` label (preserving aspect ratio,
    /// centred on white) and converts it to 1-bit.
    static func bitmap(
        from image: CGImage,
        widthDots: Int,
        heightDots: Int,
        dithering: Dithering = .threshold(128)
    ) -> MonochromeBitmap? {
        var bitmap = MonochromeBitmap(width: widthDots, height: heightDots)
        let width = bitmap.width
        let height = bitmap.height

        var gray = [UInt8](repeating: 0xFF, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }

            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: aspectFitRect(
                imageSize: CGSize(width: image.width, height: image.height),
                in: CGSize(width: widthDots, height: heightDots)
            ))
            return true
        }
        guard drawn else { return nil }

        switch dithering {
        case .threshold(let level):
            for y in 0..<height {
                for x in 0..<width where gray[y * width + x] < level {
                    bitmap[x, y] = true
                }
            }
        case .floydSteinberg:
            var values = gray.map(Float.init)
            for y in 0..<height {
                for x in 0..<width {
                    let i = y * width + x
                    let old = values[i]
                    let new: Float = old < 128 ? 0 : 255
                    if new == 0 { bitmap[x, y] = true }
                    let error = old - new
                    if x + 1 < width { values[i + 1] += error * 7 / 16 }
                    if y + 1 < height {
                        if x > 0 { values[i + width - 1] += error * 3 / 16 }
                        values[i + width] += error * 5 / 16
                        if x + 1 < width { values[i + width + 1] += error * 1 / 16 }
                    }
                }
            }
        }
        return bitmap
    }

    /// Decodes image data (JPEG, PNG, HEIC…), applying EXIF orientation, downscaled to at most
    /// `maxPixelSize` on its longest side.
    static func decodeImage(_ data: Data, maxPixelSize: Int = 2048) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func aspectFitRect(imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width, height: size.height
        )
    }
}
