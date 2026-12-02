//
//  CarouselTapHandoffTests.swift
//  KlaviyoSwiftTests
//
//  Copyright (c) 2026 Klaviyo
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.
//

@testable import KlaviyoCore
@testable import KlaviyoSwift
import UserNotifications
import XCTest

/// Card taps handed off from the carousel content extension open the card's own link.
@MainActor
final class CarouselTapHandoffTests: XCTestCase {
    private static let suiteName = "com.klaviyo.tests.carousel"
    private static let requestIdentifier = "carousel-request-1"
    private static let buttonId = "com.klaviyo.test.web"

    /// Card 2 carries a spoofed `position` to prove array order is the position (PUSH-1932).
    private static let userInfo: [AnyHashable: Any] = [
        "body": [
            "_k": ["tm": "carousel_tap_test"],
            "carousel_cards": [
                ["action": "open_app", "image_url": "https://example.com/1.jpg"],
                ["position": 9, "action": "deep_link", "url": "myapp://card/2", "image_url": "https://example.com/2.jpg"],
                ["action": "open_url", "url": "https://example.com/card/3", "image_url": "https://example.com/3.jpg"],
                ["action": "open_url", "url": "javascript:alert(1)", "image_url": "https://example.com/4.jpg"]
            ],
            "action_buttons": [
                ["id": buttonId, "label": "Visit", "action": "open_url", "url": "https://example.com/button"]
            ]
        ],
        "url": "myapp://top-level"
    ]

    private var klaviyo: KlaviyoSDK!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        klaviyo = KlaviyoSDK()
        environment = KlaviyoEnvironment.test()
        resetCanonicalCoreStores()
        LifecycleState.shared.reset()
        KlaviyoNotificationDelegate.shared.clearAutoTracked()
        DeepLinkManager.resetToProduction()

        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
        defaults.removePersistentDomain(forName: Self.suiteName)
        klaviyoSwiftEnvironment = KlaviyoSwiftEnvironment.test()
        klaviyoSwiftEnvironment.appGroupUserDefaults = { [defaults] in defaults }

        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: TEST_API_KEY))
        IdentityStore.shared.update(ProfileData(anonymousId: environment.uuid().uuidString))
        markSessionInitialized()
        _ = registerRecordingQueueStore()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: Self.suiteName)
        environment = KlaviyoEnvironment.test()
        klaviyoSwiftEnvironment = KlaviyoSwiftEnvironment.test()
        LifecycleState.shared.reset()
        DeepLinkManager.resetToProduction()
    }

    // MARK: - Helpers

    private var handoffKey: String { CarouselTapHandoff.key(for: Self.requestIdentifier) }

    private func writeHandoff(position: Int, requestIdentifier: String = requestIdentifier) {
        defaults.set([CarouselTapHandoff.positionKey: position], forKey: CarouselTapHandoff.key(for: requestIdentifier))
    }

    private func handle(
        userInfo: [AnyHashable: Any] = userInfo,
        actionIdentifier: String = UNNotificationDefaultActionIdentifier
    ) async throws {
        let response = try UNNotificationResponse.with(
            userInfo: userInfo,
            actionIdentifier: actionIdentifier,
            requestIdentifier: Self.requestIdentifier
        )
        let callback = XCTestExpectation(description: "callback is made")
        XCTAssertTrue(klaviyo.handle(notificationResponse: response) { callback.fulfill() })
        await fulfillment(of: [callback], timeout: 1.0)
    }

    private func expectDeepLink(_ expected: String) -> XCTestExpectation {
        let opened = XCTestExpectation(description: "deep link \(expected) opened")
        DeepLinkManager.openDeepLinkSpy = { url in
            XCTAssertEqual(url.absoluteString, expected)
            opened.fulfill()
        }
        return opened
    }

    private func expectNoLinkOpened() -> XCTestExpectation {
        let notOpened = XCTestExpectation(description: "no link opened")
        notOpened.isInverted = true
        DeepLinkManager.openDeepLinkSpy = { _ in notOpened.fulfill() }
        DeepLinkManager.openExternalURLSpy = { _ in notOpened.fulfill() }
        return notOpened
    }

    // MARK: - Tests

    func testCardTapOpensCardDeepLinkAndConsumesHandoff() async throws {
        writeHandoff(position: 2)
        let opened = expectDeepLink("myapp://card/2")

        try await handle()

        await fulfillment(of: [opened], timeout: 1.0)
        XCTAssertNil(defaults.dictionary(forKey: handoffKey), "the handoff is deleted once read")
    }

    func testCardAfterAnInvalidEntryKeepsItsPositionAndLink() async throws {
        let userInfo: [AnyHashable: Any] = [
            "body": [
                "_k": ["tm": "carousel_tap_test"],
                "carousel_cards": [
                    ["action": "open_app", "image_url": "https://example.com/1.jpg"],
                    NSNull(),
                    ["action": "deep_link", "url": "myapp://card/3", "image_url": "https://example.com/3.jpg"]
                ]
            ],
            "url": "myapp://top-level"
        ]
        writeHandoff(position: 3)
        let opened = expectDeepLink("myapp://card/3")

        try await handle(userInfo: userInfo)

        await fulfillment(of: [opened], timeout: 1.0)
    }

    func testOpenUrlCardOpensExternalURL() async throws {
        writeHandoff(position: 3)
        let opened = XCTestExpectation(description: "card web link opened")
        DeepLinkManager.openExternalURLSpy = { url in
            XCTAssertEqual(url.absoluteString, "https://example.com/card/3")
            opened.fulfill()
        }

        try await handle()

        await fulfillment(of: [opened], timeout: 1.0)
    }

    func testOpenAppCardOpensNoLink() async throws {
        writeHandoff(position: 1)
        let notOpened = expectNoLinkOpened()

        try await handle()

        await fulfillment(of: [notOpened], timeout: 0.3)
    }

    func testDisallowedSchemeCardIsNotOpened() async throws {
        writeHandoff(position: 4)
        let notOpened = expectNoLinkOpened()

        try await handle()

        await fulfillment(of: [notOpened], timeout: 0.3)
    }

    func testBodyTapWithoutHandoffOpensTopLevelLink() async throws {
        let opened = expectDeepLink("myapp://top-level")

        try await handle()

        await fulfillment(of: [opened], timeout: 1.0)
    }

    func testHandoffForAnotherNotificationIsLeftAlone() async throws {
        writeHandoff(position: 2, requestIdentifier: "another-request")
        let opened = expectDeepLink("myapp://top-level")

        try await handle()

        await fulfillment(of: [opened], timeout: 1.0)
        XCTAssertNotNil(defaults.dictionary(forKey: CarouselTapHandoff.key(for: "another-request")))
    }

    func testOutOfRangePositionFallsBackToTopLevelLinkAndDeletesHandoff() async throws {
        for position in [0, 9] {
            writeHandoff(position: position)
            let opened = expectDeepLink("myapp://top-level")

            try await handle()

            await fulfillment(of: [opened], timeout: 1.0)
            XCTAssertNil(defaults.dictionary(forKey: handoffKey), "position \(position)")
        }
    }

    func testButtonTapIgnoresAndKeepsHandoff() async throws {
        writeHandoff(position: 2)
        let opened = XCTestExpectation(description: "button link opened")
        DeepLinkManager.openExternalURLSpy = { url in
            XCTAssertEqual(url.absoluteString, "https://example.com/button")
            opened.fulfill()
        }

        try await handle(actionIdentifier: Self.buttonId)

        await fulfillment(of: [opened], timeout: 1.0)
    }
}
