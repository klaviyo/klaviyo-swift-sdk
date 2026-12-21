//
//  CarouselSwiftUIBody.swift
//

import SwiftUI
import UIKit

/// The state the hosted SwiftUI carousel renders. ``KlaviyoCarouselViewController`` owns it and updates
/// it on the main thread, so SwiftUI never touches the image decode queue.
final class CarouselBodyModel: ObservableObject {
    @Published var cards: [CarouselCard] = []
    /// Decoded card images by card position. A card without one shows the placeholder.
    @Published var images: [Int: UIImage] = [:]
    @Published var page = 0
    /// Height every card reserves for its title and description, from ``CarouselLayout/textHeight``.
    @Published var textHeight: CGFloat = 0
    var onTap: (CarouselCard) -> Void = { _ in }
}

/// The carousel body for iOS 14+: swipeable cards with page dots, drawn by a paged `TabView`.
@available(iOS 14.0, *)
struct CarouselBodyView: View {
    @ObservedObject var model: CarouselBodyModel
    /// Caps the text size with the `sizeCategory` environment value, the only way to cap it on iOS 14.
    /// Tests turn it on to exercise that path on a newer OS.
    var usesSizeCategoryCap = Self.defaultUsesSizeCategoryCap

    static var defaultUsesSizeCategoryCap: Bool {
        if #available(iOS 15.0, *) { return false }
        return true
    }

    var body: some View {
        TabView(selection: $model.page) {
            ForEach(Array(model.cards.enumerated()), id: \.element.position) { index, card in
                CarouselCardSwiftUIView(
                    card: card,
                    index: index,
                    count: model.cards.count,
                    image: model.images[card.position],
                    textHeight: model.textHeight,
                    onTap: { model.onTap(card) }
                )
                .tag(index)
            }
        }
        .tabViewStyle(PageTabViewStyle(indexDisplayMode: model.cards.count > 1 ? .always : .never))
        .indexViewStyle(PageIndexViewStyle(backgroundDisplayMode: .never))
        .modifier(CappedTextSize(usesSizeCategoryCap: usesSizeCategoryCap))
    }
}

/// One card: the image (or a placeholder), then the title and description.
///
/// `TabView` draws its page dots over the bottom of the page, so each card reserves
/// ``CarouselLayout/pageControlHeight`` below its text for them.
@available(iOS 14.0, *)
struct CarouselCardSwiftUIView: View {
    let card: CarouselCard
    let index: Int
    let count: Int
    let image: UIImage?
    let textHeight: CGFloat
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color(CarouselMetrics.placeholderColor)
                .aspectRatio(1 / CarouselLayout.imageAspectRatio, contentMode: .fit)
                .overlay(
                    Group {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: CarouselMetrics.imageCornerRadius, style: .circular))

            if textHeight > 0 {
                VStack(alignment: .leading, spacing: CarouselMetrics.textSpacing) {
                    if let title = card.definition.title {
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                    }
                    Text(card.definition.description ?? "")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(CarouselMetrics.descriptionMaxLines)
                }
                .padding(.top, CarouselMetrics.textTopInset)
                .padding(.horizontal, CarouselMetrics.textInset)
                .frame(maxWidth: .infinity, minHeight: textHeight, maxHeight: textHeight, alignment: .topLeading)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, CarouselLayout.pageControlHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityLabelText))
        .accessibilityAddTraits(.isButton)
        // A VoiceOver double-tap calls the tap directly, rather than relying on a synthesized touch
        // reaching the tap gesture.
        .accessibilityAction(.default, onTap)
        .accessibilityIdentifier("carousel_card_\(card.position)")
    }

    private var accessibilityLabelText: String {
        [card.definition.title, card.definition.description, "Card \(index + 1) of \(count)"]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

/// Caps the text at ``CarouselMetrics/maximumContentSizeCategory``: `dynamicTypeSize` on iOS 15+, the
/// `sizeCategory` environment value on iOS 14.
@available(iOS 14.0, *)
private struct CappedTextSize: ViewModifier {
    let usesSizeCategoryCap: Bool

    func body(content: Content) -> some View {
        if #available(iOS 15.0, *), !usesSizeCategoryCap {
            content.dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } else {
            content.modifier(SizeCategoryCap())
        }
    }
}

@available(iOS 14.0, *)
struct SizeCategoryCap: ViewModifier {
    @Environment(\.sizeCategory) private var sizeCategory

    func body(content: Content) -> some View {
        content.environment(\.sizeCategory, Self.capped(sizeCategory))
    }

    /// `ContentSizeCategory` isn't `Comparable` before iOS 15, so this lists the sizes above the cap.
    static func capped(_ category: ContentSizeCategory) -> ContentSizeCategory {
        switch category {
        case .accessibilityLarge, .accessibilityExtraLarge,
             .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
            return .accessibilityMedium
        default:
            return category
        }
    }
}

/// Hosts ``CarouselBodyView``. A non-generic subclass so `UIPageControl.appearance(whenContainedInInstancesOf:)`
/// can scope the dot colors to the carousel: `PageTabViewStyle` draws white dots, invisible on a light
/// notification.
@available(iOS 14.0, *)
final class CarouselHostingController: UIHostingController<CarouselBodyView> {
    init(model: CarouselBodyModel, usesSizeCategoryCap: Bool = CarouselBodyView.defaultUsesSizeCategoryCap) {
        let pageControl = UIPageControl.appearance(whenContainedInInstancesOf: [CarouselHostingController.self])
        pageControl.currentPageIndicatorTintColor = .label
        pageControl.pageIndicatorTintColor = .tertiaryLabel
        var body = CarouselBodyView(model: model)
        body.usesSizeCategoryCap = usesSizeCategoryCap
        super.init(rootView: body)
        view.backgroundColor = .clear
    }

    @available(*, unavailable)
    dynamic required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
