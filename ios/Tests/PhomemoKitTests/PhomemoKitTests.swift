import CoreGraphics
import Foundation
import Testing
@testable import PhomemoKit

@Suite struct M120ProtocolTests {
    @Test func printJobMatchesDocumentedLayout() {
        // 43 bytes/line × 240 lines is the example from vivier/phomemo-tools.
        var bitmap = MonochromeBitmap(width: 43 * 8, height: 240)
        bitmap[0, 0] = true

        let job = [UInt8](M120.printJob(
            for: bitmap,
            settings: .init(speed: 5, density: 15, media: .labelWithGaps)
        ))

        #expect(Array(job.prefix(11)) == [
            0x1B, 0x4E, 0x0D, 0x05,
            0x1B, 0x4E, 0x04, 0x0F,
            0x1F, 0x11, 0x0A,
        ])
        #expect(Array(job[11..<19]) == [0x1D, 0x76, 0x30, 0x00, 0x2B, 0x00, 0xF0, 0x00])
        #expect(job[19] == 0x80) // first pixel black → MSB of first raster byte
        #expect(job.count == 19 + 43 * 240 + 8)
        #expect(Array(job.suffix(8)) == [0x1F, 0xF0, 0x05, 0x00, 0x1F, 0xF0, 0x03, 0x00])
    }

    @Test func settingsAreClamped() {
        let job = [UInt8](M120.printJob(
            for: MonochromeBitmap(width: 8, height: 1),
            settings: .init(speed: 99, density: 0, media: .continuous)
        ))
        #expect(job[3] == 5)
        #expect(job[7] == 1)
        #expect(job[10] == 0x0B)
    }

    @Test func largeDimensionsAreLittleEndian() {
        let job = [UInt8](M120.printJob(for: MonochromeBitmap(width: 384, height: 0x0123)))
        #expect(Array(job[15..<19]) == [0x30, 0x00, 0x23, 0x01])
    }
}

@Suite struct BitmapTests {
    @Test func widthRoundsUpToWholeBytes() {
        let bitmap = MonochromeBitmap(width: 10, height: 2)
        #expect(bitmap.width == 16)
        #expect(bitmap.bytesPerRow == 2)
        #expect(bitmap.bytes.count == 4)
    }

    @Test func pixelPacking() {
        var bitmap = MonochromeBitmap(width: 16, height: 1)
        bitmap[0, 0] = true
        bitmap[9, 0] = true
        bitmap[15, 0] = true
        #expect(bitmap.bytes == [0x80, 0x41])
        bitmap[0, 0] = false
        #expect(bitmap.bytes == [0x00, 0x41])
    }
}

@Suite struct RasterizerTests {
    /// Image whose left half is black and right half white.
    func halfBlackImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context.makeImage()!
    }

    @Test func thresholdKeepsLeftHalfBlack() throws {
        let bitmap = try #require(Rasterizer.bitmap(
            from: halfBlackImage(width: 64, height: 32), widthDots: 64, heightDots: 32
        ))
        #expect(bitmap[0, 0])
        #expect(bitmap[31, 31])
        #expect(!bitmap[32, 0])
        #expect(!bitmap[63, 31])
    }

    @Test func aspectFitCentresImage() {
        let rect = Rasterizer.aspectFitRect(
            imageSize: CGSize(width: 100, height: 100), in: CGSize(width: 320, height: 240)
        )
        #expect(rect == CGRect(x: 40, y: 0, width: 240, height: 240))
    }

    @Test func ditheringMidGrayIsRoughlyHalfBlack() throws {
        let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let bitmap = try #require(Rasterizer.bitmap(
            from: context.makeImage()!, widthDots: 64, heightDots: 64, dithering: .floydSteinberg
        ))
        let black = bitmap.bytes.reduce(0) { $0 + $1.nonzeroBitCount }
        #expect((1600...2500).contains(black)) // ~50% of 4096
    }
}
