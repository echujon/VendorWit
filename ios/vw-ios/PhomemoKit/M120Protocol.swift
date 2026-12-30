import Foundation

/// Command encoding for the Phomemo M110 / M120 / M220 family.
///
/// The byte layout comes from the reverse-engineered protocol documented in
/// https://github.com/vivier/phomemo-tools (section "M110/M120/M220"):
///
///     1B 4E 0D <speed>            print speed, 1 (slow) – 5 (fast)
///     1B 4E 04 <density>          print density, 1 – 15
///     1F 11 <media>               0A label w/ gaps, 0B continuous, 26 label w/ black marks
///     1D 76 30 00 <wL wH> <hL hH> <raster>   GS v 0, bytes-per-line and line count, little-endian
///     1F F0 05 00                 footer
///     1F F0 03 00
nonisolated enum M120 {
    /// 203 dpi print head → 8 dots per millimetre.
    static let dotsPerMillimetre = 8
    /// 48 mm print head.
    static let maxPrintWidthDots = 384

    enum MediaType: UInt8, CaseIterable, Identifiable, Sendable {
        case labelWithGaps = 0x0A
        case continuous = 0x0B
        case labelWithMarks = 0x26

        var id: UInt8 { rawValue }

        var displayName: String {
            switch self {
            case .labelWithGaps: "Labels with gaps"
            case .continuous: "Continuous roll"
            case .labelWithMarks: "Labels with black marks"
            }
        }
    }

    struct Settings: Equatable, Sendable {
        static let speedRange = 1...5
        static let densityRange = 1...15

        var speed: Int = 3
        var density: Int = 10
        var media: MediaType = .labelWithGaps
    }

    /// Builds the complete byte stream for printing one label.
    static func printJob(for bitmap: MonochromeBitmap, settings: Settings = Settings()) -> Data {
        precondition(bitmap.height <= Int(UInt16.max), "Image too tall for a single raster block")

        let speed = UInt8(settings.speed.clamped(to: Settings.speedRange))
        let density = UInt8(settings.density.clamped(to: Settings.densityRange))

        var data = Data()
        data.reserveCapacity(bitmap.bytes.count + 32)

        // Header
        data += [0x1B, 0x4E, 0x0D, speed]
        data += [0x1B, 0x4E, 0x04, density]
        data += [0x1F, 0x11, settings.media.rawValue]

        // Raster block (GS v 0, normal mode)
        data += [0x1D, 0x76, 0x30, 0x00]
        data += UInt16(bitmap.bytesPerRow).littleEndianBytes
        data += UInt16(bitmap.height).littleEndianBytes
        data += bitmap.bytes

        // Footer
        data += [0x1F, 0xF0, 0x05, 0x00]
        data += [0x1F, 0xF0, 0x03, 0x00]
        return data
    }
}

nonisolated extension UInt16 {
    var littleEndianBytes: [UInt8] { [UInt8(self & 0xFF), UInt8(self >> 8)] }
}

nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
