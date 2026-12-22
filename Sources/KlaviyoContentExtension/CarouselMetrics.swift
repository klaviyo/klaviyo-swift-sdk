//
//  CarouselMetrics.swift
//

import UIKit

/// Text sizing and card styling shared by the UIKit card (``CarouselCardView``) and the SwiftUI card
/// (``CarouselCardSwiftUIView``), so both bodies measure and draw the same.
enum CarouselMetrics {
    static let textInset: CGFloat = 12
    static let textTopInset: CGFloat = 8
    static let textSpacing: CGFloat = 2
    static let descriptionMaxLines = 2
    static let imageCornerRadius: CGFloat = 12
    /// Matches the Android placeholder fill (#33808080).
    static let placeholderColor = UIColor.gray.withAlphaComponent(0.2)
    /// Largest text size the card text follows, so accessibility sizes can't grow the
    /// notification past what fits on screen.
    static let maximumContentSizeCategory = UIContentSizeCategory.accessibilityMedium

    /// The card text fonts at `traits`' text size, capped at ``maximumContentSizeCategory``.
    static func fonts(for traits: UITraitCollection) -> (title: UIFont, description: UIFont) {
        // Compared with `>` rather than `min(_:_:)`: `UIContentSizeCategory`'s `Comparable` conformance is
        // iOS 17+, but its operators are available on every supported iOS.
        let current = traits.preferredContentSizeCategory
        let category = current > maximumContentSizeCategory ? maximumContentSizeCategory : current
        let capped = UITraitCollection(preferredContentSizeCategory: category)
        return (
            UIFont.preferredFont(forTextStyle: .headline, compatibleWith: capped),
            UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: capped)
        )
    }

    /// Height of the text area holding a title line and the maximum description lines, so a
    /// 2-line description is never clipped at any text size.
    ///
    /// Measured with `UILabel` itself: summing `UIFont.lineHeight` comes out a fraction of a point
    /// short, and a label that's short by any amount drops its last line.
    static func textHeight(for traits: UITraitCollection) -> CGFloat {
        let fonts = fonts(for: traits)
        return ceil(
            textTopInset
                + labelHeight(font: fonts.title, lines: 1)
                + textSpacing
                + labelHeight(font: fonts.description, lines: descriptionMaxLines)
        )
    }

    private static func labelHeight(font: UIFont, lines: Int) -> CGFloat {
        let label = UILabel()
        label.font = font
        label.numberOfLines = lines
        label.text = Array(repeating: "Ag", count: lines).joined(separator: "\n")
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        return ceil(label.sizeThatFits(unbounded).height)
    }
}
