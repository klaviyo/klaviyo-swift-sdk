//
//  CarouselImageFixtures.swift
//

import ImageIO
import UIKit
import XCTest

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

    /// Writes `image` to a temp PNG file and removes it when `testCase` finishes.
    static func pngFile(_ image: UIImage, testCase: XCTestCase) throws -> URL {
        let url = temporaryURL(extension: "png", testCase: testCase)
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    /// Writes a solid green image `size` pixels to a temp PNG file, removed when `testCase` finishes.
    static func solidFile(size: CGSize, testCase: XCTestCase) throws -> URL {
        try pngFile(image(size: size, background: .green), testCase: testCase)
    }

    /// Writes `image` to a temp JPEG file tagged with an EXIF `orientation`, and removes it when `testCase`
    /// finishes. The pixels are stored as drawn; viewers rotate them by `orientation`.
    static func jpegFile(
        _ image: UIImage,
        orientation: CGImagePropertyOrientation,
        testCase: XCTestCase
    ) throws -> URL {
        let url = temporaryURL(extension: "jpg", testCase: testCase)
        let cgImage = try XCTUnwrap(image.cgImage)
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        )
        let properties = [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImageDestinationLossyCompressionQuality: 1.0
        ] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// Writes bytes that aren't an image to a temp file, removed when `testCase` finishes.
    static func nonImageFile(testCase: XCTestCase) throws -> URL {
        let url = temporaryURL(extension: "jpg", testCase: testCase)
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
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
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
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let color = try pixel(of: image, at: point)
        let dominant = isGreen ? color.green : color.red
        let other = isGreen ? color.red : color.green
        XCTAssertGreaterThan(dominant, 0.7, "pixel \(point) is \(color)", file: file, line: line)
        XCTAssertLessThan(other, 0.3, "pixel \(point) is \(color)", file: file, line: line)
    }

    private static func temporaryURL(extension pathExtension: String, testCase: XCTestCase) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("carousel-image-\(UUID())")
            .appendingPathExtension(pathExtension)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
