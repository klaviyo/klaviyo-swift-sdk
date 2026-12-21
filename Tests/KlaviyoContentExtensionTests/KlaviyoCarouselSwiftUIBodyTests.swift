//
//  KlaviyoCarouselSwiftUIBodyTests.swift
//

@testable import KlaviyoContentExtension
import SwiftUI
import XCTest

/// The iOS 14+ body of ``KlaviyoCarouselViewController``: the model the hosted SwiftUI tree renders.
/// The iOS 13 body is covered by `KlaviyoCarouselViewControllerTests`; pixels by
/// `KlaviyoCarouselSnapshotTests`.
@available(iOS 14.0, *)
@MainActor
final class KlaviyoCarouselSwiftUIBodyTests: XCTestCase {
    private static let suiteName = "com.klaviyo.tests.content-extension.swiftui"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        super.tearDown()
    }

    private func controller(
        userInfo: [AnyHashable: Any] = CarouselFixtures.userInfo(),
        loadImage: ((URL, CGSize, CGFloat) -> UIImage?)? = nil
    ) throws -> KlaviyoCarouselViewController {
        let controller = KlaviyoCarouselViewController()
        controller.appGroupDefaults = { [defaults] in defaults }
        controller.loadImage = loadImage ?? { _, _, _ in nil }
        controller.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        try controller.didReceive(.with(userInfo: userInfo, requestIdentifier: "request-1"))
        return controller
    }

    private func cards(missing: Set<Int> = []) throws -> [CarouselCard] {
        let urls = CarouselFixtures.attachments(positions: [1, 2, 3].filter { !missing.contains($0) })
        return try XCTUnwrap(CarouselCard.cards(from: CarouselFixtures.userInfo(), attachmentURLs: urls))
    }

    /// Runs the queued image decodes, then the main-thread hops they enqueued.
    private func drainImageLoads(_ controller: KlaviyoCarouselViewController) async {
        controller.imageQueue.sync {}
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testSwiftUIBodyIsTheDefaultOnIOS14() throws {
        let controller = try controller()

        XCTAssertTrue(controller.usesSwiftUIBody)
        XCTAssertTrue(controller.cardViews.isEmpty, "the UIKit cards belong to the iOS 13 body")
        XCTAssertEqual(controller.children.count, 1)
        XCTAssertTrue(controller.children[0] is CarouselHostingController)
    }

    func testModelHoldsEveryValidCard() throws {
        let controller = try controller()
        let model = controller.bodyModel

        XCTAssertEqual(model.cards.map(\.position), [1, 2, 3])
        XCTAssertEqual(model.page, 0)
        let layout = CarouselLayout(
            cards: model.cards,
            fullTextHeight: CarouselMetrics.textHeight(for: controller.traitCollection)
        )
        XCTAssertEqual(model.textHeight, layout.textHeight)
        XCTAssertEqual(controller.preferredContentSize.height, layout.contentHeight(forWidth: 300))
    }

    func testModelIsEmptyForAnInvalidCarousel() throws {
        let controller = try controller(userInfo: CarouselFixtures.userInfo(cards: []))

        XCTAssertTrue(controller.bodyModel.cards.isEmpty)
        XCTAssertEqual(controller.preferredContentSize.height, 0)
    }

    func testCardTapWritesHandoffThenOpensTheApp() throws {
        let controller = try controller()
        var opened = false
        controller.performDefaultAction = { _ in opened = true }

        // The hosted card's tap gesture calls this closure.
        controller.bodyModel.onTap(controller.bodyModel.cards[1])

        XCTAssertTrue(opened)
        let handoff = try XCTUnwrap(defaults.dictionary(forKey: CarouselTapHandoff.key(for: "request-1")))
        XCTAssertEqual(handoff[CarouselTapHandoff.positionKey] as? Int, 2)
        XCTAssertNotNil(handoff[CarouselTapHandoff.timestampKey] as? Double)
    }

    func testImagesArriveByCardPositionAndDecodeInCardOrder() async throws {
        var decoded: [URL] = []
        let controller = try controller(loadImage: { url, _, _ in
            decoded.append(url)
            return UIImage()
        })
        try controller.show(cards(missing: [2]))
        XCTAssertTrue(controller.bodyModel.images.isEmpty, "no decode before the first frame")

        await drainImageLoads(controller)

        XCTAssertEqual(
            Set(controller.bodyModel.images.keys),
            [1, 3],
            "a card without an attachment keeps its placeholder"
        )
        XCTAssertEqual(decoded.map(\.lastPathComponent), ["card-1.jpg", "card-3.jpg"])
    }

    func testReplacedCardsDropTheirPendingImages() async throws {
        // Every decode succeeds, so an image from the replaced cards would reach the model if the
        // earlier load weren't cancelled.
        let controller = try controller(loadImage: { _, _, _ in UIImage() })
        let release = DispatchSemaphore(value: 0)
        controller.imageQueue.async { release.wait() }

        try controller.show(cards())
        try controller.show(cards(missing: [1, 2]))
        release.signal()
        await drainImageLoads(controller)

        XCTAssertEqual(Set(controller.bodyModel.images.keys), [3], "only the current cards' image arrives")
        XCTAssertEqual(controller.bodyModel.cards.map(\.position), [1, 2, 3])
    }

    func testSizeCategoryCapOnlyLowersTheAccessibilitySizesAboveTheCap() {
        let above: [ContentSizeCategory] = [
            .accessibilityLarge, .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
        ]
        for category in above {
            XCTAssertEqual(SizeCategoryCap.capped(category), .accessibilityMedium, "\(category)")
        }
        let atOrBelow: [ContentSizeCategory] = [
            .extraSmall, .medium, .large, .extraExtraExtraLarge, .accessibilityMedium
        ]
        for category in atOrBelow {
            XCTAssertEqual(SizeCategoryCap.capped(category), category, "\(category)")
        }
    }
}
