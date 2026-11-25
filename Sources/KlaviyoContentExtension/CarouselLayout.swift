//
//  CarouselLayout.swift
//

import CoreGraphics

/// Size and paging math for the carousel, kept apart from UIKit so it can be unit tested.
struct CarouselLayout: Equatable {
    /// Card image height as a fraction of its width. Every card uses the same ratio, so cards
    /// don't change height while swiping. PUSH-1940 fixes the final ratio and crops to it.
    static let imageAspectRatio: CGFloat = 0.5
    /// Height reserved for a card's title and description when any card has them.
    static let cardTextHeight: CGFloat = 56
    /// Height reserved below the cards for the page dots.
    static let pageControlHeight: CGFloat = 28

    let cardCount: Int
    /// Whether any card has a title or description. All cards reserve the same text height.
    let hasText: Bool

    init(cards: [CarouselCard]) {
        cardCount = cards.count
        hasText = cards.contains { $0.definition.title != nil || $0.definition.description != nil }
    }

    /// The extension's preferred height at `width`.
    func contentHeight(forWidth width: CGFloat) -> CGFloat {
        width * Self.imageAspectRatio + (hasText ? Self.cardTextHeight : 0) + Self.pageControlHeight
    }

    /// The page showing at a horizontal scroll offset, clamped to the cards.
    func page(forOffset offset: CGFloat, pageWidth: CGFloat) -> Int {
        guard pageWidth > 0, cardCount > 0 else { return 0 }
        let page = Int((offset / pageWidth).rounded())
        return min(max(page, 0), cardCount - 1)
    }
}
