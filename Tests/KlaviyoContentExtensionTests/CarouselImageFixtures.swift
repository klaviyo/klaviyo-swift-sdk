//
//  CarouselImageFixtures.swift
//

import ImageIO
import UIKit

#if canImport(Testing)
import Testing

/// Temp files for one test. Swift Testing makes a new suite instance per test, so holding one of these as a
/// stored property removes its files when the test's suite instance is released.
final class TemporaryFiles {
    private let lock = NSLock()
    private var urls: [URL] = []

    /// A fresh temp URL with `pathExtension`, removed when this object is released.
    func makeURL(extension pathExtension: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("carousel-image-\(UUID())")
            .appendingPathExtension(pathExtension)
        lock.lock()
        urls.append(url)
        lock.unlock()
        return url
    }

    deinit {
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// Generated image files and pixel sampling for the carousel image tests.
enum CarouselImageFixtures {
    /// A solid colour rectangle within a fixture image, in top-left-origin pixel coordinates.
    struct Region {
        let rect: CGRect
        let color: UIColor
    }

    /// Draws an image `size` pixels in `background`, with `regions` painted over it in order.
    static func image(size: CGSize, background: UIColor, regions: [Region] = []) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for region in regions {
                region.color.setFill()
                context.fill(region.rect)
            }
        }
    }

    /// Writes `image` to a temp PNG file, removed when `files` is released.
    static func pngFile(_ image: UIImage, files: TemporaryFiles) throws -> URL {
        let url = files.makeURL(extension: "png")
        try #require(image.pngData()).write(to: url)
        return url
    }

    /// Writes a solid green image `size` pixels to a temp PNG file, removed when `files` is released.
    static func solidFile(size: CGSize, files: TemporaryFiles) throws -> URL {
        try pngFile(image(size: size, background: .green), files: files)
    }

    /// Writes `image` to a temp JPEG file tagged with an EXIF `orientation`, and removes it when `files` is
    /// released. The pixels are stored as drawn; viewers rotate them by `orientation`.
    static func jpegFile(
        _ image: UIImage,
        orientation: CGImagePropertyOrientation,
        files: TemporaryFiles
    ) throws -> URL {
        let url = files.makeURL(extension: "jpg")
        let cgImage = try #require(image.cgImage)
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        )
        let properties = [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImageDestinationLossyCompressionQuality: 1.0
        ] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// Writes bytes that aren't an image to a temp file, removed when `files` is released.
    static func nonImageFile(files: TemporaryFiles) throws -> URL {
        let url = files.makeURL(extension: "jpg")
        try Data("not an image".utf8).write(to: url)
        return url
    }

    /// A pixel's red and green components, from 0 to 1.
    struct Pixel {
        let red: CGFloat
        let green: CGFloat
    }

    /// The colour of the pixel at `point` (top-left origin).
    static func pixel(of image: UIImage, at point: CGPoint) throws -> Pixel {
        let cgImage = try #require(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Shift the image so the requested pixel lands on the 1x1 context; Core Graphics is bottom-left origin.
        let flippedY = CGFloat(cgImage.height) - point.y - 1
        context.draw(
            cgImage,
            in: CGRect(x: -point.x, y: -flippedY, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        )
        return Pixel(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255)
    }

    /// Asserts the pixel at `point` is mostly red or mostly green, with room for interpolation and JPEG error.
    static func assertPixel(
        _ image: UIImage,
        at point: CGPoint,
        isGreen: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let color = try pixel(of: image, at: point)
        let dominant = isGreen ? color.green : color.red
        let other = isGreen ? color.red : color.green
        #expect(dominant > 0.7, "pixel \(point) is \(color)", sourceLocation: sourceLocation)
        #expect(other < 0.3, "pixel \(point) is \(color)", sourceLocation: sourceLocation)
    }
}
#endif
