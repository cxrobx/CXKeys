import Foundation
import ImageIO

/// Only one ImageIO request at a time across the strip. A large source may need a
/// full-size compositing buffer even when the result is a small thumbnail.
@globalActor
actor CXGIFWork {
    static let shared = CXGIFWork()
}

@CXGIFWork
final class CXGIFDecoder {
    nonisolated static let maxBytes = 3_000_000
    nonisolated static let maxPixels = 240

    struct Frame: Sendable {
        let image: CGImage
        let delay: TimeInterval
    }

    private enum Storage {
        case stream(CGImageSource)
        case thumbnails([Frame])
    }
    private let storage: Storage
    nonisolated let bufferedBytes: Int
    private let count: Int
    private var index = 0

    init(data: Data, playing: Bool = true) throws {
        try Task.checkCancellation()
        guard data.count <= Self.maxBytes, data.starts(with: "GIF8".utf8),
              let source = CGImageSourceCreateWithData(data as CFData, [
                kCGImageSourceShouldCache: false
              ] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, (1...1600).contains(width),
              let height = info[kCGImagePropertyPixelHeight] as? Int, (1...1600).contains(height)
        else { throw URLError(.cannotDecodeContentData) }
        let frameCount = CGImageSourceGetCount(source)
        // ImageIO retains a canvas at the original size while compositing a GIF.
        // For big canvases, build a small loop on this serial actor and release the
        // source before the next card starts. The original is always copied intact.
        if playing && width * height > 512 * 512 {
            let length = min(frameCount, 36)
            let side = min(Self.maxPixels, Int(sqrt(196_608.0 / Double(length))))
            var frames = [Frame]()
            for i in 0..<length {
                try Task.checkCancellation()
                frames.append(try Self.decode(source, index: i, side: side))
            }
            storage = .thumbnails(frames)
            bufferedBytes = frames.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
            count = frames.count
        } else {
            storage = .stream(source)
            bufferedBytes = 0
            count = frameCount
        }
    }

    func next() throws -> Frame {
        try Task.checkCancellation()
        defer { index = (index + 1) % count }
        switch storage {
        case .stream(let source): return try Self.decode(source, index: index, side: Self.maxPixels)
        case .thumbnails(let frames): return frames[index]
        }
    }

    private static func decode(_ source: CGImageSource, index: Int, side: Int) throws -> Frame {
        return try autoreleasepool {
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = info?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
            CGImageSourceRemoveCacheAtIndex(source, index)
            // GIFs with an unspecified or near-zero delay traditionally play at 10 fps.
            // Cap fast previews at 30 fps in the keyboard.
            return Frame(image: image, delay: delay < 0.02 ? 0.1 : max(delay, 1.0 / 30))
        }
    }
}

#if DEBUG
enum CXGIFSample {
    static func data(size: Int = 320, frames: Int = 2) -> Data {
        let data = NSMutableData()
        let writer = CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frames, nil)!
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for index in 0..<frames {
            let first = index.isMultiple(of: 2)
            context.setFillColor(red: first ? 1 : 0, green: 0.2, blue: first ? 0 : 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            CGImageDestinationAddImage(writer, context.makeImage()!, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: first ? 0.32 : 0.52]
            ] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(writer))
        return data as Data
    }
}
#endif
