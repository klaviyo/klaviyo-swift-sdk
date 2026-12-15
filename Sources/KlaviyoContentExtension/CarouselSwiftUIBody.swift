//
//  CarouselSwiftUIBody.swift
//
//  SPIKE (PUSH-2168): SwiftUI carousel body hosted by KlaviyoCarouselViewController on iOS 14+.
//

import SwiftUI
import UIKit

/// Observable state the hosted SwiftUI tree renders. The controller owns it and mutates it from the
/// main thread (image arrival), so SwiftUI never touches the decode queue.
@available(iOS 14.0, *)
final class CarouselBodyModel: ObservableObject {
    @Published var cards: [CarouselCard] = []
    @Published var images: [Int: UIImage] = [:]
    @Published var page = 0
    @Published var textHeight: CGFloat = 0
    var onTap: (CarouselCard) -> Void = { _ in }
}

@available(iOS 14.0, *)
struct CarouselBodyView: View {
    @ObservedObject var model: CarouselBodyModel

    var body: some View {
        // The page dots are part of TabView's page style and draw over the bottom of the content, so
        // each card reserves `pageControlHeight` beneath its text for them.
        TabView(selection: $model.page) {
            ForEach(Array(model.cards.enumerated()), id: \.element.position) { index, card in
                CarouselCardSwiftUIView(
                    card: card,
                    index: index,
                    count: model.cards.count,
                    image: model.images[card.position],
                    textHeight: model.textHeight
                ) { model.onTap(card) }
                    .tag(index)
            }
        }
        .tabViewStyle(PageTabViewStyle(indexDisplayMode: model.cards.count > 1 ? .always : .never))
        .modifier(PageDotsStyle())
        .modifier(CappedTextSize())
        .ignoresSafeArea()
    }
}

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
            Color.gray.opacity(0.2) // placeholder, matches Android #33808080
                .aspectRatio(1 / CarouselLayout.imageAspectRatio, contentMode: .fit)
                .overlay(
                    Group {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibility(hidden: true)

            if textHeight > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.definition.title ?? "").font(.headline).lineLimit(1)
                    Text(card.definition.description ?? "")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                .padding(.top, 8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: textHeight, maxHeight: textHeight, alignment: .topLeading)
                .accessibility(hidden: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, CarouselLayout.pageControlHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibility(label: Text(label))
        .accessibility(addTraits: .isButton)
        .accessibility(identifier: "carousel_card_\(card.position)")
    }

    private var label: String {
        [card.definition.title, card.definition.description, "Card \(index + 1) of \(count)"]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

/// Dots: iOS 14 PageTabViewStyle draws white dots, which vanish on a light background. Styled
/// through UIPageControl's appearance proxy (the only hook on iOS 14); iOS 15+ also has
/// `indexViewStyle`.
@available(iOS 14.0, *)
private struct PageDotsStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.indexViewStyle(PageIndexViewStyle(backgroundDisplayMode: .never))
    }
}

/// Caps the text at accessibilityMedium. `dynamicTypeSize` is iOS 15; on iOS 14 the
/// `sizeCategory` environment value is the equivalent.
@available(iOS 14.0, *)
struct CappedTextSize: ViewModifier {
    static var forceLegacy = false // SPIKE: exercise the iOS 14 path on a newer runtime
    func body(content: Content) -> some View {
        if #available(iOS 15.0, *), !Self.forceLegacy {
            content.dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } else {
            content.modifier(LegacySizeCap())
        }
    }
}

@available(iOS 14.0, *)
private struct LegacySizeCap: ViewModifier {
    @Environment(\.sizeCategory) private var sizeCategory

    private static func isAboveCap(_ category: ContentSizeCategory) -> Bool {
        switch category {
        case .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
            return true
        default:
            return false
        }
    }
    func body(content: Content) -> some View {
        // ContentSizeCategory isn't Comparable before iOS 15, so cap by listing what's above the limit.
        content.environment(\.sizeCategory, Self.isAboveCap(sizeCategory) ? .accessibilityMedium : sizeCategory)
    }
}

/// A non-generic subclass so `UIPageControl.appearance(whenContainedInInstancesOf:)` can scope the dot
/// colors to this carousel; PageTabViewStyle draws white dots, invisible on a light notification.
@available(iOS 14.0, *)
final class CarouselHostingController: UIHostingController<CarouselBodyView> {
    static func configureAppearance() {
        let proxy = UIPageControl.appearance(whenContainedInInstancesOf: [CarouselHostingController.self])
        proxy.currentPageIndicatorTintColor = .label
        proxy.pageIndicatorTintColor = .tertiaryLabel
    }
}
