//
//  CarouselLayout.swift
//

import CoreGraphics

/// Size and paging math for the carousel, kept apart from UIKit so it can be unit tested.
struct CarouselLayout: Equatable {
    /// Card image height as a fraction of its width: 2:1, the same ratio Android crops to. Every card
    /// uses it, so cards don't change height while swiping, and ``CarouselImageLoader`` crops each
    /// image to it.
    static let imageAspectRatio: CGFloat = 0.5
    /// Height reserved below the cards for the page dots.
    static let pageControlHeight: CGFloat = 28

    let cardCount: Int
    /// Height every card reserves for its title and description: `fullTextHeight` when any card
    /// has text, otherwise 0. All cards reserve the same height so they line up while swiping.
    let textHeight: CGFloat

    var hasText: Bool { textHeight > 0 }

    /// - Parameters:
    ///   - cards: The cards to show
    ///   - fullTextHeight: The height of a title line plus the maximum description lines at the
    ///     current text size, from ``CarouselCardView/textHeight(for:)``
    init(cards: [CarouselCard], fullTextHeight: CGFloat) {
        cardCount = cards.count
        let anyText = cards.contains { $0.definition.title != nil || $0.definition.description != nil }
        textHeight = anyText ? fullTextHeight : 0
    }

    /// The extension's preferred height at `width`.
    func contentHeight(forWidth width: CGFloat) -> CGFloat {
        width * Self.imageAspectRatio + textHeight + Self.pageControlHeight
    }

    /// The page showing at a horizontal scroll offset, clamped to the cards.
    func page(forOffset offset: CGFloat, pageWidth: CGFloat) -> Int {
        guard pageWidth > 0, cardCount > 0 else { return 0 }
        let page = Int((offset / pageWidth).rounded())
        return min(max(page, 0), cardCount - 1)
    }
}
