import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageFiles {
    private enum FileError: LocalizedError {
        case unreadable(String), tooLarge, encoding

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "Couldn’t open “\(name)” as an image."
            case .tooLarge: return "Choose an image of at most 64 megapixels and 32,768 pixels per side."
            case .encoding: return "Couldn’t encode the image as a PNG."
            }
        }
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func fileName(for date: Date) -> String {
        "\(timestamp(date)).png"
    }

    static func png(_ image: CGImage) throws -> Data {
        guard let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw FileError.encoding }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FileError.encoding }
        return output as Data
    }

    static func validateSize(width: Int, height: Int) throws {
        // Bound each side before multiplying dimensions read from an untrusted file.
        guard (1...32_768).contains(width), (1...32_768).contains(height),
              width * height <= 64_000_000 else { throw FileError.tooLarge }
    }

    static func load(_ url: URL) throws -> CGImage {
        let failure = FileError.unreadable(url.lastPathComponent)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, options) else { throw failure }
        return try decode(source, failure: failure)
    }

    @MainActor
    static func pastedImage(from board: NSPasteboard) throws -> CGImage? {
        // Read raster dimensions before asking AppKit for a full-size bitmap.
        let types: [NSPasteboard.PasteboardType] = [.png, .init(UTType.jpeg.identifier),
            .init(UTType.heic.identifier), .init(UTType.gif.identifier), .tiff]
        if let type = board.availableType(from: types), let data = board.data(forType: type) {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            let failure = FileError.unreadable("Clipboard")
            guard let source = CGImageSourceCreateWithData(data as CFData, options) else { throw failure }
            return try decode(source, failure: failure)
        }

        // Preserve AppKit's support for other representations, including vectors.
        guard let pasted = NSImage(pasteboard: board) else { return nil }
        guard let width = Int(exactly: pasted.size.width.rounded(.up)),
              let height = Int(exactly: pasted.size.height.rounded(.up)) else { throw FileError.tooLarge }
        try validateSize(width: width, height: height)
        for rep in pasted.representations where rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
            try validateSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        guard let image = pasted.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        try validateSize(width: image.width, height: image.height)
        return image
    }

    private static func decode(_ source: CGImageSource, failure: FileError) throws -> CGImage {
        guard CGImageSourceGetCount(source) > 0,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = info[kCGImagePropertyPixelWidth as String] as? Int,
              let height = info[kCGImagePropertyPixelHeight as String] as? Int else { throw failure }
        try validateSize(width: width, height: height)

        // ImageIO's thumbnail API bakes in EXIF orientation. Decode the original
        // at its full pixel dimensions, ignoring any embedded low-res preview.
        let decode: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decode as CFDictionary)
        else { throw failure }
        try validateSize(width: image.width, height: image.height)
        return image
    }

    static func saveUnique(_ image: CGImage, date: Date, to directory: URL) throws -> URL {
        let data = try png(image)
        let stem = timestamp(date)
        var number = 1
        while true {
            let name = number == 1 ? "\(stem).png" : "\(stem)-\(number).png"
            let url = directory.appendingPathComponent(name)
            do {
                // Exclusive creation also protects against a racing save in another process.
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            } catch let error as POSIXError where error.code == .EEXIST {
                number += 1
            }
        }
    }
}
