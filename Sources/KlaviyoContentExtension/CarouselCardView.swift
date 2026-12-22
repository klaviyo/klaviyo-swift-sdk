//
//  CarouselCardView.swift
//

import UIKit

/// One page of the carousel on iOS 13 (iOS 14+ uses ``CarouselCardSwiftUIView``): the card image, or a
/// placeholder until it loads or when it failed in the NSE, with the card's title and description
/// beneath it.
final class CarouselCardView: UIView {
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
        let fonts = CarouselMetrics.fonts(for: traits)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = CarouselMetrics.imageCornerRadius
        imageView.backgroundColor = CarouselMetrics.placeholderColor

        let titleLabel = UILabel()
        titleLabel.font = fonts.title
        titleLabel.text = card.definition.title

        let descriptionLabel = UILabel()
        descriptionLabel.font = fonts.description
        descriptionLabel.textColor = .secondaryLabel
        descriptionLabel.numberOfLines = CarouselMetrics.descriptionMaxLines
        descriptionLabel.text = card.definition.description

        let text = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel])
        text.axis = .vertical
        text.spacing = CarouselMetrics.textSpacing
        text.isLayoutMarginsRelativeArrangement = true
        text.layoutMargins = UIEdgeInsets(
            top: CarouselMetrics.textTopInset,
            left: CarouselMetrics.textInset,
            bottom: 0,
            right: CarouselMetrics.textInset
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
