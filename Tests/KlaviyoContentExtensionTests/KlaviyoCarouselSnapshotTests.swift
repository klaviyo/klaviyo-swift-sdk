//
//  KlaviyoCarouselSnapshotTests.swift
//

@testable import KlaviyoContentExtension
import SnapshotTesting
import SwiftUI
import XCTest

/// Pixel snapshots of the iOS 14+ carousel body: light and dark backgrounds (the page dots must show on
/// both), the text size cap on iOS 15+ and iOS 14, a swiped page and a card with no text.
///
/// Reference images are per OS major version, because text and dots render slightly differently
/// between them. A test is skipped on an OS major with no reference, rather than recording one. Record
/// references for a new OS with `SNAPSHOT_TESTING_RECORD=all`.
@available(iOS 14.0, *)
@MainActor
final class KlaviyoCarouselSnapshotTests: XCTestCase {
    private static let width: CGFloat = 375

    private var osName: String { "ios\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)" }

    private func cards(withText: Bool = true) throws -> [CarouselCard] {
        let definitions: [[String: Any]] = (1...3).map { position in
            var card: [String: Any] = ["image_url": "https://cdn.example.com/\(position).jpg", "action": "open_app"]
            if withText {
                card["title"] = "Card \(position) title"
                card["description"] = "A long description that wraps onto a second line "
                    + "and is cut off after two lines of text."
            }
            return card
        }
        return try XCTUnwrap(CarouselCard.cards(
            from: CarouselFixtures.userInfo(cards: definitions),
            attachmentURLs: CarouselFixtures.attachments(positions: [1, 2, 3])
        ))
    }

    /// Renders the carousel over a notification-like background and returns the picture.
    private func render(
        cards: [CarouselCard],
        dark: Bool = false,
        category: UIContentSizeCategory = .large,
        usesSizeCategoryCap: Bool = false,
        page: Int = 0
    ) async throws -> UIImage {
        let controller = KlaviyoCarouselViewController()
        controller.loadImage = { url, _, _ in
            let colors: [UIColor] = [.systemGreen, .systemOrange, .systemPurple]
            let position = Int(url.lastPathComponent.filter(\.isNumber)) ?? 1
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            return UIGraphicsImageRenderer(size: CGSize(width: 375, height: 187.5), format: format).image { context in
                colors[(position - 1) % 3].setFill()
                context.fill(CGRect(x: 0, y: 0, width: 375, height: 187.5))
            }
        }
        let parent = UIViewController()
        parent.view.backgroundColor = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        parent.overrideUserInterfaceStyle = dark ? .dark : .light
        parent.addChild(controller)
        parent.view.addSubview(controller.view)
        controller.didMove(toParent: parent)
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        parent.setOverrideTraitCollection(traits, forChild: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.width, height: 800))
        window.rootViewController = parent
        window.makeKeyAndVisible()
        controller.view.frame = CGRect(x: 0, y: 100, width: Self.width, height: 100)
        controller.show(cards)
        controller.view.frame.size.height = controller.preferredContentSize.height
        if usesSizeCategoryCap, let host = controller.children.first as? CarouselHostingController {
            host.rootView.usesSizeCategoryCap = true
        }
        controller.bodyModel.page = page
        // Wait for every decoded image to reach the model, then for SwiftUI to finish laying out and
        // drawing them. Both are polled rather than given a fixed delay: a cold or slow runner can take
        // longer than any fixed delay, and a capture taken too early comes out blank.
        let deadline = Date().addingTimeInterval(20)
        while controller.bodyModel.images.count < cards.count, Date() < deadline {
            try await Task.sleep(nanoseconds: Self.pollInterval)
        }
        XCTAssertEqual(controller.bodyModel.images.count, cards.count, "every card image decoded")

        return try await stableCapture(until: deadline) {
            controller.view.layoutIfNeeded()
            let size = controller.view.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                parent.view.backgroundColor?.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                controller.view.layer.render(in: context.cgContext)
            }
        }
    }

    /// Captures repeatedly until ``requiredStableCaptures`` captures in a row are identical, meaning
    /// SwiftUI has finished laying out and drawing, and returns the last one.
    private func stableCapture(until deadline: Date, _ capture: () -> UIImage) async throws -> UIImage {
        try await Task.sleep(nanoseconds: Self.settleDelay)
        var image = capture()
        var stableCaptures = 0
        while stableCaptures < Self.requiredStableCaptures, Date() < deadline {
            try await Task.sleep(nanoseconds: Self.pollInterval)
            let next = capture()
            stableCaptures = next.pngData() == image.pngData() ? stableCaptures + 1 : 0
            image = next
        }
        XCTAssertEqual(stableCaptures, Self.requiredStableCaptures, "the carousel finished drawing")
        return image
    }

    private static let pollInterval: UInt64 = 50_000_000
    /// Minimum wait before the first capture, so a capture that hasn't started drawing yet isn't
    /// mistaken for a stable one.
    private static let settleDelay: UInt64 = 300_000_000
    /// Consecutive identical captures (one ``pollInterval`` apart) that count as finished drawing.
    private static let requiredStableCaptures = 10

    /// Skips the test when the current OS major has no reference image for `name`, unless
    /// `SNAPSHOT_TESTING_RECORD` asks for one to be recorded.
    private func skipWithoutReference(named name: String, file: StaticString) throws {
        let record = ProcessInfo.processInfo.environment["SNAPSHOT_TESTING_RECORD"] ?? "never"
        guard record == "never" else { return }
        let reference = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__/KlaviyoCarouselSnapshotTests/carousel.\(name)-\(osName).png")
        guard FileManager.default.fileExists(atPath: reference.path) else {
            throw XCTSkip("No \(osName) reference for '\(name)'. Record one with SNAPSHOT_TESTING_RECORD=all.")
        }
    }

    private func assertCarousel(
        named name: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ render: () async throws -> UIImage
    ) async throws {
        try skipWithoutReference(named: name, file: file)
        let image = try await render()
        assertSnapshot(
            of: image,
            as: .image(precision: 0.99, perceptualPrecision: 0.98, scale: 2),
            named: "\(name)-\(osName)",
            file: file,
            testName: "carousel",
            line: line
        )
    }

    func testLight() async throws {
        try await assertCarousel(named: "light") { try await render(cards: cards()) }
    }

    func testDarkShowsThePageDots() async throws {
        try await assertCarousel(named: "dark") { try await render(cards: cards(), dark: true) }
    }

    func testSecondPage() async throws {
        try await assertCarousel(named: "second-page") { try await render(cards: cards(), page: 1) }
    }

    func testTextIsCappedAtAccessibilityMedium() async throws {
        try await assertCarousel(named: "accessibility-xxxl") {
            try await render(cards: cards(), category: .accessibilityExtraExtraExtraLarge)
        }
    }

    func testTextIsCappedWithTheSizeCategoryOnIOS14() async throws {
        try await assertCarousel(named: "accessibility-xxxl-size-category") {
            try await render(cards: cards(), category: .accessibilityExtraExtraExtraLarge, usesSizeCategoryCap: true)
        }
    }

    func testCardsWithoutTextShowOnlyTheImage() async throws {
        try await assertCarousel(named: "no-text") { try await render(cards: cards(withText: false)) }
    }
}
