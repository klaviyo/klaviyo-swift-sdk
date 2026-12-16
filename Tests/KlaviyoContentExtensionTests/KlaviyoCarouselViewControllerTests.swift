//
//  KlaviyoCarouselViewControllerTests.swift
//

@testable import KlaviyoContentExtension
import UserNotifications
import XCTest

@MainActor
final class KlaviyoCarouselViewControllerTests: XCTestCase {
    private static let suiteName = "com.klaviyo.tests.content-extension"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        super.tearDown()
    }

    private func controller(
        userInfo: [AnyHashable: Any] = CarouselFixtures.userInfo()
    ) throws -> KlaviyoCarouselViewController {
        let controller = KlaviyoCarouselViewController()
        controller.usesSwiftUIBody = false // these tests cover the iOS 13 body
        controller.appGroupDefaults = { [defaults] in defaults }
        controller.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        try controller.didReceive(.with(userInfo: userInfo, requestIdentifier: "request-1"))
        return controller
    }

    func testRendersEveryValidCard() throws {
        let controller = try controller()

        XCTAssertEqual(controller.cardViews.map(\.card.position), [1, 2, 3])
        XCTAssertEqual(
            controller.cardViews.map(\.accessibilityIdentifier),
            ["carousel_card_1", "carousel_card_2", "carousel_card_3"]
        )
        let layout = CarouselLayout(
            cards: controller.cardViews.map(\.card),
            fullTextHeight: CarouselMetrics.textHeight(for: controller.traitCollection)
        )
        XCTAssertEqual(controller.preferredContentSize.height, layout.contentHeight(forWidth: 300))
    }

    func testRendersNothingForAnInvalidCarousel() throws {
        let controller = try controller(userInfo: CarouselFixtures.userInfo(cards: []))

        XCTAssertTrue(controller.cardViews.isEmpty)
        XCTAssertEqual(controller.preferredContentSize.height, 0)
    }

    func testCardTapWritesHandoffThenOpensTheApp() throws {
        let controller = try controller()
        var opened = false
        controller.performDefaultAction = { _ in opened = true }

        controller.tap(controller.cardViews[1].card)

        XCTAssertTrue(opened)
        let handoff = try XCTUnwrap(defaults.dictionary(forKey: CarouselTapHandoff.key(for: "request-1")))
        XCTAssertEqual(handoff[CarouselTapHandoff.positionKey] as? Int, 2)
        XCTAssertNotNil(handoff[CarouselTapHandoff.timestampKey] as? Double)
    }

    func testCardTapWithoutAppGroupStillOpensTheApp() throws {
        let controller = try controller()
        controller.appGroupDefaults = { nil }
        var opened = false
        controller.performDefaultAction = { _ in opened = true }

        controller.tap(controller.cardViews[0].card)

        XCTAssertTrue(opened)
    }

    func testHandoffKeyMatchesWhatKlaviyoSwiftReads() {
        // KlaviyoSwift's CarouselTapHandoff reads these exact names; it can't be imported here.
        XCTAssertEqual(CarouselTapHandoff.key(for: "abc"), "com.klaviyo.carousel.tap.abc")
        XCTAssertEqual(CarouselTapHandoff.positionKey, "position")
    }
}

private final class KeyedArchiver: NSKeyedArchiver {
    override func decodeObject(forKey _: String) -> Any { "" }
    override func decodeInt64(forKey _: String) -> Int64 { 0 }
}

extension UNNotification {
    /// Builds a notification for tests, since `UNNotification` has no public initializer.
    static func with(userInfo: [AnyHashable: Any], requestIdentifier: String) throws -> UNNotification {
        let content = UNMutableNotificationContent()
        content.userInfo = userInfo
        let request = UNNotificationRequest(identifier: requestIdentifier, content: content, trigger: nil)
        let notification = try XCTUnwrap(UNNotification(coder: KeyedArchiver(requiringSecureCoding: false)))
        notification.setValue(request, forKey: "request")
        return notification
    }
}
