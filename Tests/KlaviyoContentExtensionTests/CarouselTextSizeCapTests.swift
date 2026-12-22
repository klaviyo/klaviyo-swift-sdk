//
//  CarouselTextSizeCapTests.swift
//

@testable import KlaviyoContentExtension
import UIKit
import XCTest

/// The card text follows Dynamic Type up to `accessibilityMedium` and no further, in both bodies: the
/// UIKit card's fonts and the text height the SwiftUI body is given both come from ``CarouselMetrics``.
final class CarouselTextSizeCapTests: XCTestCase {
    private func fonts(_ category: UIContentSizeCategory) -> (title: UIFont, description: UIFont) {
        CarouselMetrics.fonts(for: UITraitCollection(preferredContentSizeCategory: category))
    }

    private func uncappedFonts(_ category: UIContentSizeCategory) -> (title: UIFont, description: UIFont) {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return (
            UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits),
            UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        )
    }

    func testSizesAboveTheCapAreLimitedToIt() {
        let capped = fonts(.accessibilityMedium)
        let above: [UIContentSizeCategory] = [
            .accessibilityLarge,
            .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge
        ]
        for category in above {
            XCTAssertEqual(fonts(category).title.pointSize, capped.title.pointSize, "\(category) title")
            XCTAssertEqual(fonts(category).description.pointSize, capped.description.pointSize, "\(category) description")
        }
        XCTAssertGreaterThan(
            uncappedFonts(.accessibilityExtraExtraExtraLarge).title.pointSize,
            capped.title.pointSize,
            "the cap is doing something at this size"
        )
    }

    func testSizesAtOrBelowTheCapAreUntouched() {
        let atOrBelow: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
            .accessibilityMedium
        ]
        for category in atOrBelow {
            XCTAssertEqual(fonts(category).title.pointSize, uncappedFonts(category).title.pointSize, "\(category) title")
            XCTAssertEqual(
                fonts(category).description.pointSize,
                uncappedFonts(category).description.pointSize,
                "\(category) description"
            )
        }
    }

    func testTextStillGrowsUpToTheCap() {
        XCTAssertGreaterThan(fonts(.extraExtraLarge).title.pointSize, fonts(.large).title.pointSize)
        XCTAssertGreaterThan(fonts(.accessibilityMedium).title.pointSize, fonts(.extraExtraExtraLarge).title.pointSize)
    }

    func testUnspecifiedCategoryIsNotCapped() {
        XCTAssertEqual(fonts(.unspecified).title.pointSize, uncappedFonts(.unspecified).title.pointSize)
    }

    func testTextHeightStopsGrowingAtTheCap() {
        func height(_ category: UIContentSizeCategory) -> CGFloat {
            CarouselMetrics.textHeight(for: UITraitCollection(preferredContentSizeCategory: category))
        }
        XCTAssertEqual(height(.accessibilityExtraExtraExtraLarge), height(.accessibilityMedium))
        XCTAssertGreaterThan(height(.accessibilityMedium), height(.large))
    }

    /// The SwiftUI body is laid out with the capped text height, at every size above the cap.
    @available(iOS 14.0, *)
    @MainActor
    func testSwiftUIBodyTextHeightIsCapped() throws {
        func modelTextHeight(_ category: UIContentSizeCategory) throws -> CGFloat {
            let parent = UIViewController()
            let controller = KlaviyoCarouselViewController()
            controller.loadImage = { _, _, _ in nil }
            parent.addChild(controller)
            parent.view.addSubview(controller.view)
            controller.didMove(toParent: parent)
            parent.setOverrideTraitCollection(
                UITraitCollection(preferredContentSizeCategory: category),
                forChild: controller
            )
            controller.view.frame = CGRect(x: 0, y: 0, width: 375, height: 300)
            try controller.show(XCTUnwrap(CarouselCard.cards(from: CarouselFixtures.userInfo(), attachmentURLs: [:])))
            XCTAssertTrue(controller.usesSwiftUIBody)
            return controller.bodyModel.textHeight
        }
        let capped = try modelTextHeight(.accessibilityMedium)
        for category: UIContentSizeCategory in [.accessibilityLarge, .accessibilityExtraExtraExtraLarge] {
            XCTAssertEqual(try modelTextHeight(category), capped, "\(category)")
        }
        XCTAssertGreaterThan(capped, try modelTextHeight(.large), "the text height follows sizes below the cap")
    }
}
