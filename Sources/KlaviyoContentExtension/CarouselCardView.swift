//
//  CarouselCardView.swift
//

import UIKit

/// One page of the carousel: the card image, or a placeholder until it loads or when it failed in the
/// NSE, with the card's title and description beneath it.
final class CarouselCardView: UIView {
    private static let textInset: CGFloat = 12
    private static let textTopInset: CGFloat = 8
    private static let textSpacing: CGFloat = 2
    private static let descriptionMaxLines = 2
    private static let imageCornerRadius: CGFloat = 12
    /// Matches the Android placeholder fill (#33808080).
    private static let placeholderColor = UIColor.gray.withAlphaComponent(0.2)
    /// Largest text size the card text follows, so accessibility sizes can't grow the
    /// notification past what fits on screen.
    private static let maximumContentSizeCategory = UIContentSizeCategory.accessibilityMedium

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

    let card: CarouselCard
    private let imageView = UIImageView()

    /// The card's image. `nil` shows the placeholder. The image view's size is fixed by the card ratio,
    /// so setting it never changes the layout.
    var image: UIImage? {
        get { imageView.image }
        set { imageView.image = newValue }
    }

    /// The image area's frame, for tests.
    var imageFrame: CGRect { imageView.frame }

    /// - Parameters:
    ///   - textHeight: Height reserved for the title and description; 0 hides them.
    ///   - traits: The traits `textHeight` was measured with, so the labels use the same fonts.
    ///     The view's own traits aren't set until it joins the hierarchy.
    init(card: CarouselCard, index: Int, count: Int, textHeight: CGFloat, traits: UITraitCollection) {
        self.card = card
        super.init(frame: .zero)
        let fonts = Self.fonts(for: traits)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = Self.imageCornerRadius
        imageView.backgroundColor = Self.placeholderColor

        let titleLabel = UILabel()
        titleLabel.font = fonts.title
        titleLabel.text = card.definition.title

        let descriptionLabel = UILabel()
        descriptionLabel.font = fonts.description
        descriptionLabel.textColor = .secondaryLabel
        descriptionLabel.numberOfLines = Self.descriptionMaxLines
        descriptionLabel.text = card.definition.description

        let text = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel])
        text.axis = .vertical
        text.spacing = Self.textSpacing
        text.isLayoutMarginsRelativeArrangement = true
        text.layoutMargins = UIEdgeInsets(
            top: Self.textTopInset,
            left: Self.textInset,
            bottom: 0,
            right: Self.textInset
        )
        text.isHidden = textHeight == 0

        let stack = UIStackView(arrangedSubviews: [imageView, text])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            imageView.heightAnchor.constraint(
                equalTo: imageView.widthAnchor,
                multiplier: CarouselLayout.imageAspectRatio
            ),
            text.heightAnchor.constraint(equalToConstant: textHeight)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [card.definition.title, card.definition.description, "Card \(index + 1) of \(count)"]
            .compactMap { $0 }
            .joined(separator: ", ")
        accessibilityIdentifier = "carousel_card_\(card.position)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
