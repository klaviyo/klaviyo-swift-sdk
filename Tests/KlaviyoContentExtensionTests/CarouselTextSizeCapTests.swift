//
//  CarouselTextSizeCapTests.swift
//

@testable import KlaviyoContentExtension
import UIKit
import XCTest

/// The card text follows Dynamic Type up to `accessibilityMedium` and no further.
final class CarouselTextSizeCapTests: XCTestCase {
    private func fonts(_ category: UIContentSizeCategory) -> (title: UIFont, description: UIFont) {
        CarouselCardView.fonts(for: UITraitCollection(preferredContentSizeCategory: category))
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
}
