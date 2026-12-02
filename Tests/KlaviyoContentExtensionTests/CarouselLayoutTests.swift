//
//  CarouselLayoutTests.swift
//

@testable import KlaviyoContentExtension
import UIKit
import XCTest

final class CarouselLayoutTests: XCTestCase {
    private static let fullTextHeight: CGFloat = 72

    private func layout(cards: [[String: Any]] = CarouselFixtures.cards) throws -> CarouselLayout {
        let parsed = try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(cards: cards),
            attachmentURLs: [:]
        ))
        return CarouselLayout(cards: parsed, fullTextHeight: Self.fullTextHeight)
    }

    func testHeightReservesTextWhenAnyCardHasText() throws {
        let layout = try layout()

        XCTAssertTrue(layout.hasText)
        XCTAssertEqual(
            layout.contentHeight(forWidth: 300),
            150 + Self.fullTextHeight + CarouselLayout.pageControlHeight
        )
    }

    func testHeightSkipsTextWhenNoCardHasText() throws {
        let untitled = CarouselFixtures.cards.map { $0.filter { $0.key != "title" && $0.key != "description" } }
        let layout = try layout(cards: untitled)

        XCTAssertFalse(layout.hasText)
        XCTAssertEqual(layout.textHeight, 0)
        XCTAssertEqual(layout.contentHeight(forWidth: 300), 150 + CarouselLayout.pageControlHeight)
    }

    func testHeightIsTheSameWithMissingImages() throws {
        let withImages = try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(),
            attachmentURLs: CarouselFixtures.attachments(positions: [1, 2, 3])
        ))

        XCTAssertEqual(
            CarouselLayout(cards: withImages, fullTextHeight: Self.fullTextHeight),
            try layout(),
            "a placeholder card doesn't change the size"
        )
    }

    func testPageRoundsToNearestCardAndClamps() throws {
        let layout = try layout()

        XCTAssertEqual(layout.page(forOffset: 0, pageWidth: 300), 0)
        XCTAssertEqual(layout.page(forOffset: 160, pageWidth: 300), 1)
        XCTAssertEqual(layout.page(forOffset: 600, pageWidth: 300), 2)
        XCTAssertEqual(layout.page(forOffset: 900, pageWidth: 300), 2, "overscroll stays on the last card")
        XCTAssertEqual(layout.page(forOffset: -50, pageWidth: 300), 0, "overscroll stays on the first card")
        XCTAssertEqual(layout.page(forOffset: 300, pageWidth: 0), 0, "no width before layout")
    }

    func testTextHeightFitsATitleAndTwoDescriptionLines() {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let title = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits)
        let description = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)

        XCTAssertGreaterThanOrEqual(
            CarouselCardView.textHeight(for: traits),
            title.lineHeight + description.lineHeight * 2,
            "a 2-line description isn't clipped"
        )
    }

    func testTextHeightGrowsWithTextSizeUpToTheCap() {
        func height(_ category: UIContentSizeCategory) -> CGFloat {
            CarouselCardView.textHeight(for: UITraitCollection(preferredContentSizeCategory: category))
        }

        XCTAssertGreaterThan(height(.extraExtraLarge), height(.large))
        XCTAssertEqual(height(.accessibilityExtraExtraExtraLarge), height(.accessibilityMedium))
    }
}
