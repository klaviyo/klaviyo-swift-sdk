//
//  CarouselCardView.swift
//

import UIKit

/// One page of the carousel: the card image, or a placeholder when it failed in the NSE, with the
/// card's title and description beneath it.
final class CarouselCardView: UIView {
    private static let textInset: CGFloat = 12
    private static let textTopInset: CGFloat = 8
    private static let textSpacing: CGFloat = 2
    private static let descriptionMaxLines = 2
    private static let imageCornerRadius: CGFloat = 12
    /// Matches the Android placeholder fill (#33808080).
    private static let placeholderColor = UIColor.gray.withAlphaComponent(0.2)

    let card: CarouselCard

    init(card: CarouselCard, index: Int, count: Int, reservesText: Bool) {
        self.card = card
        super.init(frame: .zero)

        let imageView = UIImageView(image: card.loadImage())
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = Self.imageCornerRadius
        imageView.backgroundColor = Self.placeholderColor

        let titleLabel = UILabel()
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.text = card.definition.title

        let descriptionLabel = UILabel()
        descriptionLabel.font = .preferredFont(forTextStyle: .subheadline)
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
        text.isHidden = !reservesText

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
            text.heightAnchor.constraint(equalToConstant: CarouselLayout.cardTextHeight)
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
