//
//  CarouselCardTests.swift
//

@testable import KlaviyoContentExtension
import XCTest

final class CarouselCardTests: XCTestCase {
    func testJoinsEachCardToItsAttachmentByPosition() throws {
        let cards = try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(),
            attachmentURLs: CarouselFixtures.attachments(positions: [1, 2, 3])
        ))

        XCTAssertEqual(cards.map(\.position), [1, 2, 3])
        XCTAssertEqual(cards.map(\.imageURL?.lastPathComponent), ["card-1.jpg", "card-2.jpg", "card-3.jpg"])
        XCTAssertEqual(cards[0].definition.title, "Card 1")
    }

    func testCardWithMissingAttachmentIsKeptWithoutAnImage() throws {
        let cards = try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(),
            attachmentURLs: CarouselFixtures.attachments(positions: [1, 3])
        ))

        XCTAssertEqual(cards.map(\.position), [1, 2, 3], "every valid card renders, as on Android")
        XCTAssertNil(cards[1].imageURL, "card 2 shows a placeholder")
    }

    func testInvalidCardKeepsLaterPositionsAlignedWithAttachments() throws {
        var rawCards = CarouselFixtures.cards
        rawCards.insert(["action": "open_app"], at: 1) // no image_url, so the parser drops it
        let cards = try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(cards: rawCards),
            attachmentURLs: CarouselFixtures.attachments(positions: [1, 3, 4])
        ))

        XCTAssertEqual(cards.map(\.position), [1, 3, 4], "positions count the dropped card, matching the NSE")
        XCTAssertEqual(cards.map(\.imageURL?.lastPathComponent), ["card-1.jpg", "card-3.jpg", "card-4.jpg"])
    }

    func testTooFewValidCardsIsNotACarousel() {
        let userInfo = CarouselFixtures.userInfo(cards: [CarouselFixtures.cards[0]])

        XCTAssertNil(CarouselCard.cards(from: userInfo, attachmentURLs: [:]))
    }
}
