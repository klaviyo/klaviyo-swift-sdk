//
//  CarouselTextSizeCapTests.swift
//

@testable import KlaviyoContentExtension
import UIKit

#if canImport(Testing)
import Testing

/// The card text follows Dynamic Type up to `accessibilityMedium` and no further, in both bodies: the
/// UIKit card's fonts and the text height the SwiftUI body is given both come from ``CarouselMetrics``.
@Suite
@MainActor
struct CarouselTextSizeCapTests {
    private func fonts(_ category: UIContentSizeCategory) -> (title: UIFont, description: UIFont) {
        CarouselMetrics.fonts(for: UITraitCollection(preferredContentSizeCategory: category))
    }

    private func uncappedFonts(_ category: UIContentSizeCategory) -> (title: UIFont, description: UIFont) {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return (
            UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits),
            UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        )
    }

    // MARK: - Fonts

    @Test(arguments: [
        UIContentSizeCategory.accessibilityLarge,
        .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge,
        .accessibilityExtraExtraExtraLarge
    ])
    func sizesAboveTheCapAreLimitedToIt(category: UIContentSizeCategory) {
        let capped = fonts(.accessibilityMedium)

        #expect(fonts(category).title.pointSize == capped.title.pointSize)
        #expect(fonts(category).description.pointSize == capped.description.pointSize)
    }

    @Test
    func systemFontKeepsGrowingAboveTheCap() {
        #expect(
            uncappedFonts(.accessibilityExtraExtraExtraLarge).title.pointSize
                > fonts(.accessibilityMedium).title.pointSize,
            "the cap is doing something at this size"
        )
    }

    @Test(arguments: [
        UIContentSizeCategory.extraSmall,
        .small,
        .medium,
        .large,
        .extraLarge,
        .extraExtraLarge,
        .extraExtraExtraLarge,
        .accessibilityMedium
    ])
    func sizesAtOrBelowTheCapAreUntouched(category: UIContentSizeCategory) {
        #expect(fonts(category).title.pointSize == uncappedFonts(category).title.pointSize)
        #expect(fonts(category).description.pointSize == uncappedFonts(category).description.pointSize)
    }

    @Test
    func textStillGrowsUpToTheCap() {
        #expect(fonts(.extraExtraLarge).title.pointSize > fonts(.large).title.pointSize)
        #expect(fonts(.accessibilityMedium).title.pointSize > fonts(.extraExtraExtraLarge).title.pointSize)
    }

    @Test
    func unspecifiedCategoryIsNotCapped() {
        #expect(fonts(.unspecified).title.pointSize == uncappedFonts(.unspecified).title.pointSize)
    }

    // MARK: - Text height

    @Test
    func textHeightStopsGrowingAtTheCap() {
        func height(_ category: UIContentSizeCategory) -> CGFloat {
            CarouselMetrics.textHeight(for: UITraitCollection(preferredContentSizeCategory: category))
        }

        #expect(height(.accessibilityExtraExtraExtraLarge) == height(.accessibilityMedium))
        #expect(height(.accessibilityMedium) > height(.large))
    }

    /// The text height the SwiftUI body is laid out with when the controller is shown at `category`.
    @available(iOS 14.0, *)
    private func swiftUIBodyTextHeight(_ category: UIContentSizeCategory) throws -> CGFloat {
        let parent = UIViewController()
        let controller = KlaviyoCarouselViewController()
        controller.loadImage = { _, _, _ in nil }
        parent.addChild(controller)
        parent.view.addSubview(controller.view)
        controller.didMove(toParent: parent)
        parent.setOverrideTraitCollection(
            UITraitCollection(preferredContentSizeCategory: category),
            forChild: controller
        )
        controller.view.frame = CGRect(x: 0, y: 0, width: 375, height: 300)
        try controller.show(#require(CarouselCard.cards(from: CarouselFixtures.userInfo(), attachmentURLs: [:])))
        #expect(controller.usesSwiftUIBody)
        return controller.bodyModel.textHeight
    }

    @available(iOS 14.0, *)
    @Test(arguments: [UIContentSizeCategory.accessibilityLarge, .accessibilityExtraExtraExtraLarge])
    func swiftUIBodyTextHeightIsCapped(category: UIContentSizeCategory) throws {
        let height = try swiftUIBodyTextHeight(category)
        let capped = try swiftUIBodyTextHeight(.accessibilityMedium)

        #expect(height == capped)
    }

    @available(iOS 14.0, *)
    @Test
    func swiftUIBodyTextHeightFollowsSizesBelowTheCap() throws {
        let capped = try swiftUIBodyTextHeight(.accessibilityMedium)
        let large = try swiftUIBodyTextHeight(.large)

        #expect(capped > large)
    }
}
#endif
