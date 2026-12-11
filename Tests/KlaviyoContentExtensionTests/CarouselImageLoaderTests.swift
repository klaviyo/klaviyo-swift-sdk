//
//  CarouselImageLoaderTests.swift
//

@testable import KlaviyoContentExtension
import XCTest

final class CarouselImageLoaderTests: XCTestCase {
    private typealias Fixtures = CarouselImageFixtures

    private let target = CGSize(width: 600, height: 300)

    // MARK: - Crop and downsample

    func testSquareImageIsCroppedToTheCardRatio() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 1000, height: 1000), testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, target)
    }

    func testLandscapeImageKeepsItsCenter() throws {
        // At 600x300 the crop keeps the middle 2000x1000 of the source. Green covers that and 2% more,
        // so any red in the result means the crop drifted off center.
        let source = Fixtures.image(
            size: CGSize(width: 3000, height: 1000),
            background: .red,
            regions: [.init(rect: CGRect(x: 460, y: 0, width: 2080, height: 1000), color: .green)]
        )
        let url = try Fixtures.pngFile(source, testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, target)
        try assertCornersAreGreen(image)
    }

    func testPortraitImageKeepsItsCenter() throws {
        // At 600x300 the crop keeps the middle 1000x500 of the source.
        let source = Fixtures.image(
            size: CGSize(width: 1000, height: 2000),
            background: .red,
            regions: [.init(rect: CGRect(x: 0, y: 730, width: 1000, height: 540), color: .green)]
        )
        let url = try Fixtures.pngFile(source, testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, target, "a portrait source isn't shrunk to the target width as its height")
        try assertCornersAreGreen(image)
    }

    func testSmallImageIsCroppedButNotUpscaled() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 200, height: 200), testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, CGSize(width: 200, height: 100))
    }

    func testOnePixelImageIsReturnedUncropped() throws {
        // At the 2:1 card ratio a 1x1 image would crop to 1x0, which has no pixels to draw.
        let url = try Fixtures.solidFile(size: CGSize(width: 1, height: 1), testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, CGSize(width: 1, height: 1))
    }

    func testRotatedJPEGIsDecodedUpright() throws {
        // Stored 200x100 with its top 40 rows red. EXIF orientation 6 displays it rotated 90° clockwise,
        // as 100x200 with the red on the right.
        let stored = Fixtures.image(
            size: CGSize(width: 200, height: 100),
            background: .green,
            regions: [.init(rect: CGRect(x: 0, y: 0, width: 200, height: 40), color: .red)]
        )
        let url = try Fixtures.jpegFile(stored, orientation: .right, testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.size, CGSize(width: 100, height: 50))
        try Fixtures.assertPixel(image, at: CGPoint(x: 20, y: 25), isGreen: true)
        try Fixtures.assertPixel(image, at: CGPoint(x: 90, y: 25), isGreen: false)
    }

    func testScaleSetsThePointSize() throws {
        let url = try Fixtures.solidFile(size: CGSize(width: 1000, height: 1000), testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 3))

        XCTAssertEqual(image.scale, 3)
        XCTAssertEqual(image.size, CGSize(width: 200, height: 100))
    }

    func testWideGamutImageKeepsItsColorSpace() throws {
        let displayP3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: displayP3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(colorSpace: displayP3, components: [0, 1, 0, 1]) ?? UIColor.green.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        let source = try UIImage(cgImage: XCTUnwrap(context.makeImage()))
        let url = try Fixtures.pngFile(source, testCase: self)

        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))

        XCTAssertEqual(image.cgImage?.colorSpace?.name, CGColorSpace.displayP3, "not clipped to sRGB")
    }

    func testMissingFileReturnsNil() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).png")

        XCTAssertNil(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))
    }

    func testNonImageFileReturnsNil() throws {
        let url = try Fixtures.nonImageFile(testCase: self)

        XCTAssertNil(CarouselImageLoader.image(at: url, pixelSize: target, scale: 1))
    }

    // MARK: - Decode cap

    func testVeryTallImageIsDecodedWithinTheCapAndStillCropsToTheCardRatio() throws {
        // At the 1170x585 card size this source's cover scale is 1, so uncapped it would decode at its
        // full 12000 px height.
        let cardTarget = CGSize(width: 1170, height: 585)
        let source = Fixtures.image(
            size: CGSize(width: 1170, height: 12_000),
            background: .red,
            regions: [.init(rect: CGRect(x: 0, y: 5600, width: 1170, height: 800), color: .green)]
        )
        let url = try Fixtures.pngFile(source, testCase: self)

        XCTAssertEqual(
            CarouselImageLoader.decodeMaxPixelSize(sourceSize: source.size, target: cardTarget),
            CarouselImageLoader.maxDecodePixelSize
        )
        let image = try XCTUnwrap(CarouselImageLoader.image(at: url, pixelSize: cardTarget, scale: 1))

        XCTAssertEqual(image.size.width / image.size.height, 2, accuracy: 0.01)
        XCTAssertLessThanOrEqual(image.size.width, CarouselImageLoader.maxDecodePixelSize)
        XCTAssertLessThanOrEqual(image.size.height, CarouselImageLoader.maxDecodePixelSize)
        try assertCornersAreGreen(image)
    }

    func testDecodeSizeOfNormalImagesIsUnchanged() {
        let cardTarget = CGSize(width: 1170, height: 585)

        // A 4:3 source is scaled until its crop covers the card width.
        XCTAssertEqual(
            CarouselImageLoader.decodeMaxPixelSize(sourceSize: CGSize(width: 4000, height: 3000), target: cardTarget),
            ceil(4000 * (1170.0 / 4000))
        )
        // A 2:1 source twice the target.
        XCTAssertEqual(
            CarouselImageLoader.decodeMaxPixelSize(sourceSize: CGSize(width: 2340, height: 1170), target: cardTarget),
            1170
        )
        // Smaller than the target: never upscaled.
        XCTAssertEqual(
            CarouselImageLoader.decodeMaxPixelSize(sourceSize: CGSize(width: 800, height: 600), target: cardTarget),
            800
        )
    }

    // MARK: - Pixel size

    func testPixelSizeIsCardWidthAtScreenScale() {
        XCTAssertEqual(
            CarouselImageLoader.pixelSize(forCardWidth: 390, displayScale: 3),
            CGSize(width: 1170, height: 585)
        )
    }

    func testPixelSizeWithoutAWidthUsesTheFallback() {
        XCTAssertEqual(
            CarouselImageLoader.pixelSize(forCardWidth: 0, displayScale: 3),
            CGSize(width: CarouselImageLoader.fallbackPixelWidth, height: CarouselImageLoader.fallbackPixelWidth / 2)
        )
    }

    func testPixelSizeWithoutAScaleUsesTheMainScreen() {
        let width = (390 * UIScreen.main.scale).rounded()

        XCTAssertEqual(
            CarouselImageLoader.pixelSize(forCardWidth: 390, displayScale: 0),
            CGSize(width: width, height: (width / 2).rounded())
        )
    }

    func testPixelSizeIsCapped() {
        XCTAssertEqual(
            CarouselImageLoader.pixelSize(forCardWidth: 1000, displayScale: 3),
            CGSize(width: CarouselImageLoader.maxPixelWidth, height: CarouselImageLoader.maxPixelWidth / 2)
        )
    }

    // MARK: - Helpers

    private func assertCornersAreGreen(_ image: UIImage, file: StaticString = #filePath, line: UInt = #line) throws {
        let inset: CGFloat = 2
        let maxX = image.size.width * image.scale - 1 - inset
        let maxY = image.size.height * image.scale - 1 - inset
        for corner in [CGPoint(x: inset, y: inset), CGPoint(x: maxX, y: inset),
                       CGPoint(x: inset, y: maxY), CGPoint(x: maxX, y: maxY)] {
            try Fixtures.assertPixel(image, at: corner, isGreen: true, file: file, line: line)
        }
    }
}
