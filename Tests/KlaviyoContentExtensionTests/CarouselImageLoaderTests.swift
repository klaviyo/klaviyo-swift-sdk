//
//  CarouselImageLoaderTests.swift
//

@testable import KlaviyoContentExtension
import UIKit

#if canImport(Testing)
import Testing

@Suite
struct CarouselImageLoaderTests {
    private typealias Fixtures = CarouselImageFixtures

    private let files = TemporaryFiles()
    private let target = CGSize(width: 600, height: 300)

    // MARK: - Crop and downsample

    @Test
    func squareImageIsCroppedToTheCardRatio() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 1000, height: 1000), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == target)
    }

    @Test
    func landscapeImageKeepsItsCenter() throws {
        // At 600x300 the crop keeps the middle 2000x1000 of the source. Green covers that and 2% more,
        // so any red in the result means the crop drifted off center.
        let source = Fixtures.image(
            size: CGSize(width: 3000, height: 1000),
            background: .red,
            regions: [.init(rect: CGRect(x: 460, y: 0, width: 2080, height: 1000), color: .green)]
        )
        let url = try Fixtures.pngFile(source, files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == target)
        try assertCornersAreGreen(image)
    }

    @Test
    func portraitImageKeepsItsCenter() throws {
        // At 600x300 the crop keeps the middle 1000x500 of the source.
        let source = Fixtures.image(
            size: CGSize(width: 1000, height: 2000),
            background: .red,
            regions: [.init(rect: CGRect(x: 0, y: 730, width: 1000, height: 540), color: .green)]
        )
        let url = try Fixtures.pngFile(source, files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == target, "a portrait source isn't shrunk to the target width as its height")
        try assertCornersAreGreen(image)
    }

    @Test
    func smallImageIsCroppedButNotUpscaled() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 200, height: 200), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == CGSize(width: 200, height: 100))
    }

    @Test
    func onePixelImageIsReturnedUncropped() throws {
        // At the 2:1 card ratio a 1x1 image would crop to 1x0, which has no pixels to draw.
        let url = try Fixtures.solidFile(size: CGSize(width: 1, height: 1), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == CGSize(width: 1, height: 1))
    }

    @Test
    func onePixelWideImageIsReturnedUncropped() throws {
        // A 1x100 image has a whole-pixel crop width of 1 but a height of 0 at the 2:1 card ratio.
        let url = try Fixtures.solidFile(size: CGSize(width: 1, height: 100), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == CGSize(width: 1, height: 100))
    }

    @Test
    func onePixelTallImageStillProducesAnImage() throws {
        // A 100x1 image crops to 2x1 at the 2:1 card ratio.
        let url = try Fixtures.solidFile(size: CGSize(width: 100, height: 1), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size.width >= 1 && image.size.height >= 1)
    }

    @Test
    func rotatedJPEGIsDecodedUpright() throws {
        // Stored 200x100 with its top 40 rows red. EXIF orientation 6 displays it rotated 90° clockwise,
        // as 100x200 with the red on the right.
        let stored = Fixtures.image(
            size: CGSize(width: 200, height: 100),
            background: .green,
            regions: [.init(rect: CGRect(x: 0, y: 0, width: 200, height: 40), color: .red)]
        )
        let url = try Fixtures.jpegFile(stored, orientation: .right, files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.size == CGSize(width: 100, height: 50))
        try Fixtures.assertPixel(image, at: CGPoint(x: 20, y: 25), isGreen: true)
        try Fixtures.assertPixel(image, at: CGPoint(x: 90, y: 25), isGreen: false)
    }

    @Test
    func scaleSetsThePointSize() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 1000, height: 1000), files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 3))

        #expect(image.scale == 3)
        #expect(image.size == CGSize(width: 200, height: 100))
    }

    @Test
    func wideGamutImageKeepsItsColorSpace() throws {
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: displayP3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(colorSpace: displayP3, components: [0, 1, 0, 1]) ?? UIColor.green.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        let source = try UIImage(cgImage: #require(context.makeImage()))
        let url = try Fixtures.pngFile(source, files: files)

        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        #expect(image.cgImage?.colorSpace?.name == CGColorSpace.displayP3, "not clipped to sRGB")
    }

    @Test
    func missingFileReturnsNil() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).png")

        #expect(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1) == nil)
    }

    @Test
    func nonImageFileReturnsNil() throws {
        let url = try Fixtures.nonImageFile(files: files)

        #expect(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1) == nil)
    }

    // MARK: - Decode cap

    @Test
    func veryTallImageIsDecodedWithinTheCapAndStillCropsToTheCardRatio() throws {
        // At the 1170x585 card size this source's cover scale is 1, so uncapped it would decode at its
        // full 12000 px height.
        let cardTarget = CGSize(width: 1170, height: 585)
        let source = Fixtures.image(
            size: CGSize(width: 1170, height: 12_000),
            background: .red,
            regions: [.init(rect: CGRect(x: 0, y: 5600, width: 1170, height: 800), color: .green)]
        )
        let url = try Fixtures.pngFile(source, files: files)

        let decodeSize = CarouselImageLoader.decodeMaxPixelSize(sourceSize: source.size, target: cardTarget)
        #expect(decodeSize == CarouselImageLoader.maxDecodePixelSize)
        let image = try #require(CarouselImageLoader.image(at: url, pixelSize: cardTarget, scale: 1))

        #expect(abs(image.size.width / image.size.height - 2) <= 0.01)
        #expect(image.size.width <= CarouselImageLoader.maxDecodePixelSize)
        #expect(image.size.height <= CarouselImageLoader.maxDecodePixelSize)
        try assertCornersAreGreen(image)
    }

    @Test
    func decodeSizeOfNormalImagesIsUnchanged() {
        let cardTarget = CGSize(width: 1170, height: 585)

        func decodeSize(_ width: CGFloat, _ height: CGFloat) -> CGFloat {
            CarouselImageLoader.decodeMaxPixelSize(sourceSize: CGSize(width: width, height: height), target: cardTarget)
        }

        // A 4:3 source is scaled until its crop covers the card width.
        let expectedCoverSize: CGFloat = ceil(4000 * (1170.0 / 4000))
        #expect(decodeSize(4000, 3000) == expectedCoverSize)
        // A 2:1 source twice the target.
        #expect(decodeSize(2340, 1170) == 1170)
        // Smaller than the target: never upscaled.
        #expect(decodeSize(800, 600) == 800)
    }

    // MARK: - Pixel size

    @Test
    func pixelSizeIsCardWidthAtScreenScale() {
        #expect(CarouselImageLoader.pixelSize(forCardWidth: 390, displayScale: 3) == CGSize(width: 1170, height: 585))
    }

    @Test
    func pixelSizeWithoutAWidthUsesTheFallback() {
        let fallbackWidth = CarouselImageLoader.fallbackPixelWidth

        #expect(
            CarouselImageLoader.pixelSize(forCardWidth: 0, displayScale: 3) ==
                CGSize(width: fallbackWidth, height: fallbackWidth / 2)
        )
    }

    @Test
    func pixelSizeWithoutAScaleUsesTheMainScreen() {
        let width = (390 * UIScreen.main.scale).rounded()

        #expect(
            CarouselImageLoader.pixelSize(forCardWidth: 390, displayScale: 0) ==
                CGSize(width: width, height: (width / 2).rounded())
        )
    }

    @Test
    func pixelSizeIsCapped() {
        #expect(
            CarouselImageLoader.pixelSize(forCardWidth: 1000, displayScale: 3) ==
                CGSize(width: CarouselImageLoader.maxPixelWidth, height: CarouselImageLoader.maxPixelWidth / 2)
        )
    }

    // MARK: - Helpers

    private func assertCornersAreGreen(_ image: UIImage, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let inset: CGFloat = 2
        let maxX = image.size.width * image.scale - 1 - inset
        let maxY = image.size.height * image.scale - 1 - inset
        for corner in [CGPoint(x: inset, y: inset), CGPoint(x: maxX, y: inset),
                       CGPoint(x: inset, y: maxY), CGPoint(x: maxX, y: maxY)] {
            try Fixtures.assertPixel(image, at: corner, isGreen: true, sourceLocation: sourceLocation)
        }
    }
}
#endif
